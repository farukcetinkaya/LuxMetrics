defmodule Plausible.Insights.RateLimiter do
  @moduledoc """
  Token bucket rate limiter for AI Insights API.
  
  This module implements rate limiting to:
  - Control LLM API costs
  - Prevent abuse and DoS
  - Ensure fair usage across sites
  
  ## Rate Limit Tiers
  
  - **Per-Site**: 60 requests/minute, 500/hour, 2000/day
  - **Per-User**: 30 requests/minute
  - **LLM Calls**: 20 requests/minute (higher cost operations)
  
  ## Token Bucket Algorithm
  
  Uses a sliding window token bucket:
  1. Each bucket starts with `limit` tokens
  2. Each request consumes 1 token
  3. Tokens refill at a constant rate
  4. Request is rejected if bucket is empty
  
  ## Usage
  
      # Check if request is allowed
      case RateLimiter.check("example.com", :site) do
        :ok -> proceed_with_request()
        {:error, :rate_limited, retry_after} -> reject_with_429(retry_after)
      end
  """

  use GenServer
  require Logger

  # ==========================================================================
  # CONSTANTS
  # ==========================================================================

  @table_name :insights_rate_limits

  # Rate limit configurations per type
  # {limit, window_seconds}
  @limits %{
    site: %{
      minute: {60, 60},      # 60 requests per minute
      hour: {500, 3600},     # 500 requests per hour
      day: {2000, 86400}     # 2000 requests per day
    },
    user: %{
      minute: {30, 60}       # 30 requests per minute per user
    },
    llm: %{
      minute: {20, 60},      # 20 LLM calls per minute (expensive!)
      hour: {100, 3600}      # 100 LLM calls per hour
    }
  }

  # ==========================================================================
  # CLIENT API
  # ==========================================================================

  @doc """
  Start the rate limiter GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Check if a request is allowed under rate limits.
  
  ## Arguments
  
  - `identifier` - Unique identifier (domain, user_id, etc.)
  - `type` - Rate limit type (:site, :user, :llm)
  
  ## Returns
  
  - `:ok` - Request is allowed
  - `{:error, :rate_limited, retry_after_seconds}` - Rate limit exceeded
  
  ## Example
  
      case RateLimiter.check("example.com", :site) do
        :ok -> 
          # Proceed with request
          Insights.generate(site, date_range)
          
        {:error, :rate_limited, retry_after} ->
          # Return 429 Too Many Requests
          conn
          |> put_status(429)
          |> put_resp_header("Retry-After", to_string(retry_after))
          |> json(%{error: "Rate limit exceeded"})
      end
  """
  @spec check(String.t(), atom()) :: :ok | {:error, :rate_limited, integer()}
  def check(identifier, type) when type in [:site, :user, :llm] do
    limits = Map.get(@limits, type, %{})
    now = System.system_time(:second)
    
    # Check all windows for this type
    limits
    |> Enum.reduce(:ok, fn {window, {limit, window_seconds}}, acc ->
      case acc do
        :ok ->
          key = build_key(identifier, type, window)
          
          case get_bucket(key, now, window_seconds) do
            {count, _} when count >= limit ->
              # Rate limit exceeded
              retry_after = calculate_retry_after(key, now, window_seconds)
              {:error, :rate_limited, retry_after}
            
            _ ->
              # Under limit
              :ok
          end
        
        error -> error
      end
    end)
  end

  @doc """
  Record a request for rate limiting.
  
  Call this after a successful request to increment the counter.
  
  ## Example
  
      # After generating insights
      RateLimiter.record("example.com", :site)
  """
  @spec record(String.t(), atom()) :: :ok
  def record(identifier, type) when type in [:site, :user, :llm] do
    limits = Map.get(@limits, type, %{})
    now = System.system_time(:second)
    
    # Record in all windows for this type
    Enum.each(limits, fn {window, {_limit, window_seconds}} ->
      key = build_key(identifier, type, window)
      increment_bucket(key, now, window_seconds)
    end)
    
    :ok
  end

  @doc """
  Get current usage statistics for an identifier.
  
  ## Example
  
      RateLimiter.usage("example.com", :site)
      # => %{
      #      minute: %{used: 15, limit: 60, remaining: 45},
      #      hour: %{used: 123, limit: 500, remaining: 377},
      #      day: %{used: 456, limit: 2000, remaining: 1544}
      #    }
  """
  @spec usage(String.t(), atom()) :: map()
  def usage(identifier, type) do
    limits = Map.get(@limits, type, %{})
    now = System.system_time(:second)
    
    limits
    |> Enum.map(fn {window, {limit, window_seconds}} ->
      key = build_key(identifier, type, window)
      {count, _} = get_bucket(key, now, window_seconds)
      
      {window, %{
        used: count,
        limit: limit,
        remaining: max(0, limit - count)
      }}
    end)
    |> Map.new()
  end

  @doc """
  Reset rate limits for an identifier.
  
  Use for testing or when granting temporary unlimited access.
  """
  @spec reset(String.t(), atom()) :: :ok
  def reset(identifier, type) do
    limits = Map.get(@limits, type, %{})
    
    Enum.each(limits, fn {window, _} ->
      key = build_key(identifier, type, window)
      :ets.delete(@table_name, key)
    end)
    
    Logger.info("[RateLimiter] Reset limits for #{identifier} (#{type})")
    :ok
  end

  # ==========================================================================
  # SERVER CALLBACKS
  # ==========================================================================

  @impl true
  def init(_opts) do
    # Create ETS table for rate limit buckets
    table = :ets.new(@table_name, [
      :named_table,
      :set,
      :public,
      read_concurrency: true,
      write_concurrency: true
    ])
    
    Logger.info("[RateLimiter] Initialized with limits: #{inspect(@limits)}")
    {:ok, %{table: table}}
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS
  # ==========================================================================

  # Build unique key for rate limit bucket
  # Format: {identifier, type, window, bucket_start_time}
  defp build_key(identifier, type, window) do
    {identifier, type, window}
  end

  # Get current bucket state
  # Returns {count, bucket_start}
  defp get_bucket(key, now, window_seconds) do
    case :ets.lookup(@table_name, key) do
      [{^key, count, bucket_start}] ->
        # Check if bucket is still valid (within window)
        if now - bucket_start < window_seconds do
          {count, bucket_start}
        else
          # Bucket expired, return empty
          {0, now}
        end
      
      [] ->
        # No bucket, return empty
        {0, now}
    end
  end

  # Increment bucket counter
  defp increment_bucket(key, now, window_seconds) do
    case :ets.lookup(@table_name, key) do
      [{^key, count, bucket_start}] when now - bucket_start < window_seconds ->
        # Update existing bucket
        :ets.insert(@table_name, {key, count + 1, bucket_start})
      
      _ ->
        # Create new bucket
        :ets.insert(@table_name, {key, 1, now})
    end
  end

  # Calculate seconds until rate limit resets
  defp calculate_retry_after(key, now, window_seconds) do
    case :ets.lookup(@table_name, key) do
      [{^key, _count, bucket_start}] ->
        max(1, window_seconds - (now - bucket_start))
      
      [] ->
        window_seconds
    end
  end
end
