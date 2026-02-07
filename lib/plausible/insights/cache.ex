defmodule Plausible.Insights.Cache do
  @moduledoc """
  High-performance ETS-based caching layer for AI Insights.
  
  This module implements intelligent caching with the "stale-while-revalidate" pattern,
  which provides fast responses while keeping data fresh in the background.
  
  ## Features
  
  - **ETS Storage**: In-memory caching for sub-millisecond reads
  - **TTL Management**: Configurable expiration times
  - **Stale-While-Revalidate**: Return stale data while refreshing in background
  - **Automatic Cleanup**: Periodic garbage collection of expired entries
  - **Statistics**: Cache hit/miss tracking for monitoring
  
  ## Cache States
  
  - `{:ok, data}` - Fresh cache hit (within TTL)
  - `{:stale, data}` - Stale but usable (within stale window)
  - `{:miss, nil}` - Cache miss (no data or expired)
  
  ## Configuration
  
  Environment variables:
  - `INSIGHTS_CACHE_TTL`: Time-to-live in seconds (default: 300)
  - `INSIGHTS_CACHE_STALE_TTL`: Stale window in seconds (default: 3600)
  """

  use GenServer
  require Logger

  # ==========================================================================
  # CONSTANTS
  # ==========================================================================

  # ETS table name for cache storage
  @table_name :insights_cache

  # Default TTL: 5 minutes (fresh data window)
  @default_ttl :timer.seconds(300)

  # Stale TTL: 1 hour (stale-while-revalidate window)
  @stale_ttl :timer.seconds(3600)

  # Cleanup interval: Every 10 minutes
  @cleanup_interval :timer.minutes(10)

  # ==========================================================================
  # CLIENT API
  # ==========================================================================

  @doc """
  Start the cache GenServer.
  
  Initializes the ETS table and starts the cleanup scheduler.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Get cached insights for a domain and date range.
  
  ## Returns
  
  - `{:ok, data}` - Fresh cache hit
  - `{:stale, data}` - Stale but usable
  - `{:miss, nil}` - Cache miss
  
  ## Example
  
      case Cache.get("example.com", date_range) do
        {:ok, cached} -> # Use cached data
        {:stale, data} -> # Use stale data, refresh in background
        {:miss, nil} -> # Generate fresh data
      end
  """
  @spec get(String.t(), Date.Range.t()) :: {:ok, map()} | {:stale, map()} | {:miss, nil}
  def get(domain, date_range) do
    key = build_key(domain, date_range)
    now = System.system_time(:millisecond)
    
    case :ets.lookup(@table_name, key) do
      [{^key, data, inserted_at, ttl}] ->
        age = now - inserted_at
        
        cond do
          # Within fresh TTL - fully valid cache hit
          age < ttl ->
            Logger.debug("[Cache] HIT for #{domain}")
            update_stats(:hit)
            {:ok, data}
          
          # Within stale window - return stale, trigger background refresh
          age < @stale_ttl ->
            Logger.debug("[Cache] STALE for #{domain}")
            update_stats(:stale)
            {:stale, data}
          
          # Expired beyond stale window - treat as miss
          true ->
            Logger.debug("[Cache] EXPIRED for #{domain}")
            update_stats(:miss)
            {:miss, nil}
        end
      
      # No entry found
      [] ->
        Logger.debug("[Cache] MISS for #{domain}")
        update_stats(:miss)
        {:miss, nil}
    end
  end

  @doc """
  Store insights in cache.
  
  ## Example
  
      Cache.put("example.com", date_range, insights_data)
      # => :ok
  """
  @spec put(String.t(), Date.Range.t(), map(), keyword()) :: :ok
  def put(domain, date_range, data, opts \\ []) do
    key = build_key(domain, date_range)
    ttl = Keyword.get(opts, :ttl, @default_ttl)
    now = System.system_time(:millisecond)
    
    # Store: {key, data, inserted_at, ttl}
    :ets.insert(@table_name, {key, data, now, ttl})
    
    Logger.debug("[Cache] PUT for #{domain}")
    :ok
  end

  @doc """
  Invalidate cache for a specific domain.
  
  Useful when site data changes and cache should be cleared.
  
  ## Example
  
      Cache.invalidate("example.com")
      # => :ok
  """
  @spec invalidate(String.t()) :: :ok
  def invalidate(domain) do
    # Delete all keys matching this domain
    pattern = {{:_, domain, :_}, :_, :_, :_}
    :ets.match_delete(@table_name, pattern)
    
    Logger.info("[Cache] Invalidated cache for #{domain}")
    :ok
  end

  @doc """
  Clear all cached data.
  
  Use with caution - clears entire cache.
  """
  @spec clear() :: :ok
  def clear do
    :ets.delete_all_objects(@table_name)
    reset_stats()
    
    Logger.info("[Cache] Cleared all cache data")
    :ok
  end

  @doc """
  Get cache statistics for monitoring.
  
  ## Example
  
      Cache.stats()
      # => %{
      #      hits: 1234,
      #      misses: 56,
      #      stale: 78,
      #      hit_rate: 0.92,
      #      entries: 150,
      #      memory_bytes: 1024000
      #    }
  """
  @spec stats() :: map()
  def stats do
    hits = get_stat(:hits)
    misses = get_stat(:misses)
    stale = get_stat(:stale)
    total = hits + misses + stale
    
    hit_rate = if total > 0, do: Float.round(hits / total, 3), else: 0.0
    
    # Get ETS table info
    info = :ets.info(@table_name) || []
    
    %{
      hits: hits,
      misses: misses,
      stale: stale,
      hit_rate: hit_rate,
      entries: Keyword.get(info, :size, 0),
      memory_bytes: Keyword.get(info, :memory, 0) * :erlang.system_info(:wordsize)
    }
  end

  @doc """
  Get idempotency key result.
  """
  def get_idempotency(key) do
    case :ets.lookup(@table_name, {:idempotency, key}) do
      [{_, result, _, _}] -> result
      [] -> nil
    end
  end

  @doc """
  Store idempotency result (TTL: 1 hour).
  """
  def put_idempotency(key, result) do
    # Store with 1 hour TTL
    now = System.system_time(:millisecond)
    ttl = :timer.hours(1)
    :ets.insert(@table_name, {{:idempotency, key}, result, now, ttl})
    :ok
  end

  # ==========================================================================
  # SERVER CALLBACKS
  # ==========================================================================

  @impl true
  def init(_opts) do
    # Create ETS table with public access for fast reads
    table = :ets.new(@table_name, [
      :named_table,
      :set,
      :public,                    # Allow reads from any process
      read_concurrency: true,     # Optimize for concurrent reads
      write_concurrency: true     # Optimize for concurrent writes
    ])
    
    # Create stats table
    :ets.new(:insights_cache_stats, [
      :named_table,
      :set,
      :public,
      read_concurrency: true,
      write_concurrency: true
    ])
    
    # Initialize stats counters
    reset_stats()
    
    # Schedule periodic cleanup
    schedule_cleanup()
    
    Logger.info("[Cache] Initialized with TTL=#{@default_ttl}ms, stale=#{@stale_ttl}ms")
    {:ok, %{table: table}}
  end

  @impl true
  def handle_info(:cleanup, state) do
    # Run cleanup in background
    Task.start(fn -> cleanup_expired() end)
    
    # Schedule next cleanup
    schedule_cleanup()
    
    {:noreply, state}
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS
  # ==========================================================================

  # Build cache key from domain and date range
  # Key format: {:insights, domain, "YYYY-MM-DD:YYYY-MM-DD"}
  defp build_key(domain, date_range) do
    range_str = "#{Date.to_iso8601(date_range.first)}:#{Date.to_iso8601(date_range.last)}"
    {:insights, domain, range_str}
  end

  # Remove expired entries from cache
  defp cleanup_expired do
    now = System.system_time(:millisecond)
    
    # Find and delete all expired entries
    expired_count = 
      :ets.foldl(fn 
        {key, _data, inserted_at, _ttl}, count when now - inserted_at > @stale_ttl ->
          :ets.delete(@table_name, key)
          count + 1
        _, count -> 
          count
      end, 0, @table_name)
    
    if expired_count > 0 do
      Logger.info("[Cache] Cleaned up #{expired_count} expired entries")
    end
  end

  # Schedule next cleanup
  defp schedule_cleanup do
    Process.send_after(self(), :cleanup, @cleanup_interval)
  end

  # Update cache statistics
  defp update_stats(:hit), do: :ets.update_counter(:insights_cache_stats, :hits, 1, {:hits, 0})
  defp update_stats(:miss), do: :ets.update_counter(:insights_cache_stats, :misses, 1, {:misses, 0})
  defp update_stats(:stale), do: :ets.update_counter(:insights_cache_stats, :stale, 1, {:stale, 0})

  # Get stat value
  defp get_stat(key) do
    case :ets.lookup(:insights_cache_stats, key) do
      [{^key, value}] -> value
      [] -> 0
    end
  end

  # Reset all stats
  defp reset_stats do
    :ets.insert(:insights_cache_stats, {:hits, 0})
    :ets.insert(:insights_cache_stats, {:misses, 0})
    :ets.insert(:insights_cache_stats, {:stale, 0})
  end
end
