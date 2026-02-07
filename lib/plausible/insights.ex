defmodule Plausible.Insights do
  @moduledoc """
  AI-powered analytics insights engine - Professional Grade.
  
  Transforms Plausible from a passive analytics tool into an active decision engine
  that detects anomalies, explains causes, and recommends actions in natural language.
  
  ## Features
  
  - **Advanced Anomaly Detection**: Composite scoring with z-score, modified z-score,
    trend analysis, and seasonality adjustment
  - **Intelligent Caching**: High-performance ETS caching with stale-while-revalidate
  - **Rate Limiting**: Token bucket rate limiting to control API costs
  - **Smart Actions**: Context-aware action generation with impact/effort scoring
  - **Email Notifications**: Real-time alerts and scheduled digests
  
  ## Pipeline
  
  `ClickHouse → FeatureStore → AdvancedDetector → CauseAnalyzer → ActionGenerator → LLM → API`
  
  ## Usage Example
  
      # Generate insights for last 7 days
      {:ok, insights} = Plausible.Insights.generate(site, date_range)
      
      # Force refresh with LLM
      {:ok, insights} = Plausible.Insights.generate(site, date_range, 
        force_refresh: true, 
        llm_enabled: true
      )
  """

  # ==========================================================================
  # ALIASES & IMPORTS
  # ==========================================================================

  alias Plausible.Insights.{
    FeatureStore,       # Collects metrics from ClickHouse
    AdvancedDetector,   # Composite anomaly scoring
    CauseAnalyzer,      # Correlation analysis
    ActionGenerator,    # Smart recommendations
    LLM,                # OpenAI/Anthropic integration
    Cache,              # ETS caching layer
    RateLimiter,        # Token bucket rate limiting
    Notifier            # Email notifications
  }

  require Logger

  # ==========================================================================
  # TYPE DEFINITIONS
  # ==========================================================================

  @type insight_result :: %{
          summary: String.t(),       # Executive summary in natural language
          anomalies: list(map()),    # Detected anomalies with severity
          causes: list(map()),       # Probable causes with confidence
          actions: list(map()),      # Prioritized recommendations
          metadata: map()            # Processing info (cached, timing, etc.)
        }

  # ==========================================================================
  # PUBLIC API
  # ==========================================================================

  @doc """
  Generate AI-powered insights for a site within the given date range.
  
  This is the main entry point for the Insights API. It orchestrates the entire
  pipeline from data collection to insight generation.
  
  ## Options
  
    * `:force_refresh` - Skip cache and regenerate insights (default: false)
    * `:include_actions` - Include recommended actions (default: true)
    * `:llm_enabled` - Use LLM for natural language summary (default: from config)
    * `:send_alerts` - Send email alerts for critical anomalies (default: false)
    * `:user_id` - User ID for rate limiting (optional)
  
  ## Returns
  
    * `{:ok, insight_result()}` - Success with insights data
    * `{:error, {:rate_limited, retry_after}}` - Rate limit exceeded
    * `{:error, term()}` - Other errors
  
  ## Examples
  
      # Basic usage
      date_range = Date.range(~D[2024-01-01], ~D[2024-01-07])
      {:ok, insights} = Plausible.Insights.generate(site, date_range)
      
      # With options
      {:ok, insights} = Plausible.Insights.generate(site, date_range,
        force_refresh: true,
        llm_enabled: true,
        send_alerts: true
      )
  """
  @spec generate(Plausible.Site.t(), Date.Range.t(), keyword()) ::
          {:ok, insight_result()} | {:error, term()}
  def generate(site, date_range, opts \\ []) do
    start_time = System.monotonic_time(:millisecond)
    force_refresh = Keyword.get(opts, :force_refresh, false)
    
    # Step 0: Check tier access (P0 fix: prevent free tier from using AI)
    with :ok <- check_tier_access(site),
         :ok <- check_rate_limit(site, opts) do
      
      # Step 2: Try to serve from cache first (performance optimization)
      # Uses stale-while-revalidate pattern for better UX
      case {force_refresh, Cache.get(site.domain, date_range)} do
        
        # Cache hit - return immediately
        {false, {:ok, cached}} ->
          {:ok, Map.put(cached, :metadata, %{cached: true, generated_at: cached.metadata.generated_at})}
        
        # Stale cache - return stale data and refresh in background
        # This provides fast response while keeping data fresh
        {false, {:stale, stale}} ->
          spawn(fn -> refresh_insights(site, date_range, opts) end)
          {:ok, Map.put(stale, :metadata, %{cached: true, stale: true, generated_at: stale.metadata.generated_at})}
        
        # Cache miss or force refresh - generate fresh insights
        _ ->
          generate_fresh(site, date_range, opts, start_time)
      end
    end
  end

  @doc """
  Check if AI insights feature is enabled globally.
  
  Returns true if INSIGHTS_ENABLED environment variable is set to "true".
  """
  @spec enabled?() :: boolean()
  def enabled? do
    Application.get_env(:plausible, :insights_enabled, false)
  end

  @doc """
  Get usage statistics for a site.
  
  Returns rate limit usage and cache statistics for monitoring.
  
  ## Example
  
      stats = Plausible.Insights.usage_stats("example.com")
      # => %{
      #      rate_limits: %{minute: %{used: 5, limit: 10}},
      #      cache: %{hit_rate: 0.85, ...}
      #    }
  """
  @spec usage_stats(String.t()) :: map()
  def usage_stats(domain) do
    rate_usage = RateLimiter.usage(domain, :site)
    cache_stats = Cache.stats()
    
    %{
      rate_limits: rate_usage,
      cache: cache_stats
    }
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS - Core Pipeline
  # ==========================================================================

  # Generate fresh insights by running the full pipeline
  defp generate_fresh(site, date_range, opts, start_time) do
    # Pipeline: FeatureStore → Detector → Analyzer → Generator → LLM
    with {:ok, feature_store} <- FeatureStore.build(site, date_range),      # Collect metrics
         {:ok, anomalies} <- AdvancedDetector.detect(feature_store),         # Detect anomalies
         {:ok, causes} <- CauseAnalyzer.analyze(anomalies, feature_store),   # Analyze causes
         {:ok, actions} <- ActionGenerator.generate(anomalies, causes),       # Generate actions
         {:ok, response} <- build_response(feature_store, anomalies, causes, actions, opts) do
      
      # Record rate limit usage after successful generation
      RateLimiter.record(site.domain, :site)
      
      # Calculate processing time for monitoring
      processing_time = System.monotonic_time(:millisecond) - start_time
      
      # Build metadata for debugging and monitoring
      result = Map.put(response, :metadata, %{
        cached: false,
        generated_at: DateTime.utc_now() |> DateTime.to_iso8601(),
        processing_time_ms: processing_time,
        anomaly_count: length(anomalies),
        llm_used: Keyword.get(opts, :llm_enabled, llm_enabled?())
      })
      
      # Store in cache for future requests
      Cache.put(site.domain, date_range, result)
      
      # Send email alerts for critical anomalies (async)
      if Keyword.get(opts, :send_alerts, false) do
        Task.start(fn -> Notifier.send_alert(site, anomalies) end)
      end
      
      {:ok, result}
    end
  end

  # Background refresh for stale cache entries
  defp refresh_insights(site, date_range, opts) do
    case generate_fresh(site, date_range, opts, System.monotonic_time(:millisecond)) do
      {:ok, _} -> :ok
      {:error, reason} -> Logger.warning("Background insights refresh failed: #{inspect(reason)}")
    end
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS - Response Building
  # ==========================================================================

  # Short-circuit: No anomalies = no LLM call needed (P1 cost optimization)
  defp build_response(_feature_store, [], _causes, _actions, _opts) do
    Logger.info("Insights Short-Circuit: No anomalies detected. Skipping LLM call.")
    {:ok, %{
      summary: "No significant anomalies detected in the selected period. Your metrics are performing within expected ranges.",
      anomalies: [],
      causes: [],
      actions: []
    }}
  end

  # Build the final response, optionally using LLM for natural language summary
  defp build_response(feature_store, anomalies, causes, actions, opts) do
    llm_enabled = Keyword.get(opts, :llm_enabled, llm_enabled?())
    include_actions = Keyword.get(opts, :include_actions, true)

    if llm_enabled do
      # Try LLM first, fallback to static if it fails
      case LLM.reason(feature_store, anomalies, causes, include_actions: include_actions) do
        {:ok, llm_response} ->
          # Merge LLM actions with generated actions
          merged_actions = if include_actions do
            merge_actions(llm_response.actions, actions)
          else
            []
          end
          {:ok, %{llm_response | actions: merged_actions}}
        
        {:error, :llm_disabled} ->
          {:ok, build_static_response(anomalies, causes, actions, include_actions)}
        
        {:error, reason} ->
          # Log and fallback to static response
          Logger.warning("LLM call failed, using static response: #{inspect(reason)}")
          {:ok, build_static_response(anomalies, causes, actions, include_actions)}
      end
    else
      {:ok, build_static_response(anomalies, causes, actions, include_actions)}
    end
  end

  # Merge LLM-generated actions with rule-based actions
  # Prefers LLM actions but falls back to generated if empty
  defp merge_actions(llm_actions, generated_actions) when is_list(llm_actions) do
    if Enum.empty?(llm_actions) do
      format_actions(generated_actions)
    else
      llm_actions
    end
  end
  defp merge_actions(_, generated_actions), do: format_actions(generated_actions)

  # Build response without using LLM (faster, no API cost)
  defp build_static_response(anomalies, causes, actions, include_actions) do
    %{
      summary: generate_smart_summary(anomalies, causes),
      anomalies: format_anomalies(anomalies),
      causes: format_causes(causes),
      actions: if(include_actions, do: format_actions(actions), else: [])
    }
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS - Summary Generation
  # ==========================================================================

  # Generate summary when no anomalies detected
  defp generate_smart_summary([], _causes) do
    "No significant anomalies detected in the selected period. Your metrics are performing within expected ranges."
  end

  # Generate summary for detected anomalies
  defp generate_smart_summary(anomalies, causes) do
    # Find the most significant anomaly by composite score
    top_anomaly = Enum.max_by(anomalies, & &1.composite_score, fn -> nil end)
    
    if top_anomaly do
      # Build human-readable summary
      direction_text = if top_anomaly.direction == :up, do: "increased", else: "decreased"
      metric_text = top_anomaly.metric |> Atom.to_string() |> String.replace("_", " ")
      
      # Include cause if available
      cause_text = case Enum.at(causes, 0) do
        nil -> ""
        cause -> " This appears to be related to #{String.downcase(cause.description)}."
      end
      
      # Add severity prefix for critical issues
      severity_text = case top_anomaly.severity do
        :critical -> "Critical alert: "
        :high -> "Important: "
        _ -> ""
      end
      
      "#{severity_text}Your #{metric_text} has #{direction_text} by #{abs(Float.round(top_anomaly.deviation, 1))}% compared to historical averages.#{cause_text}"
    else
      "Detected #{length(anomalies)} metric changes in the selected period requiring attention."
    end
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS - Data Formatting
  # ==========================================================================

  # Format anomalies for API response
  defp format_anomalies(anomalies) do
    Enum.map(anomalies, fn anomaly ->
      %{
        metric: anomaly.metric,
        value: anomaly.value,
        baseline: anomaly.baseline,
        deviation: anomaly.deviation,
        severity: anomaly.severity,
        direction: anomaly.direction,
        confidence: Map.get(anomaly, :confidence, 0.8),
        trend: Map.get(anomaly, :trend),
        composite_score: Map.get(anomaly, :composite_score)
      }
    end)
  end

  # Format causes for API response
  defp format_causes(causes) do
    Enum.map(causes, fn cause ->
      %{
        description: cause.description,
        confidence: cause.confidence
      }
    end)
  end

  # Format actions for API response (limit to top 5)
  defp format_actions(actions) do
    actions
    |> Enum.take(5)
    |> Enum.map(fn action ->
      %{
        id: Map.get(action, :id, UUID.uuid4()),
        title: action.title,
        description: Map.get(action, :description, ""),
        priority: action.priority,
        impact: action.impact,
        effort: Map.get(action, :effort, :medium),
        category: Map.get(action, :category, :general)
      }
    end)
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS - Rate Limiting
  # ==========================================================================

  # Check all applicable rate limits before processing
  defp check_rate_limit(site, opts) do
    user_id = Keyword.get(opts, :user_id)
    llm_enabled = Keyword.get(opts, :llm_enabled, llm_enabled?())
    
    # Check site-level rate limit (e.g., 60 req/min per site)
    site_result = RateLimiter.check(site.domain, :site)
    
    # Check LLM-specific rate limit if LLM is enabled (controls API costs)
    llm_result = if llm_enabled do
      RateLimiter.check(site.domain, :llm)
    else
      :ok
    end
    
    # Check user-level rate limit if user_id provided
    user_result = if user_id do
      RateLimiter.check("user:#{user_id}", :user)
    else
      :ok
    end
    
    # Return first error or :ok if all pass
    case {site_result, llm_result, user_result} do
      {:ok, :ok, :ok} -> :ok
      {{:error, :rate_limited, retry}, _, _} -> {:error, {:rate_limited, retry}}
      {_, {:error, :rate_limited, retry}, _} -> {:error, {:rate_limited, retry}}
      {_, _, {:error, :rate_limited, retry}} -> {:error, {:rate_limited, retry}}
    end
  end

  # Check if LLM is enabled in configuration
  defp llm_enabled? do
    Application.get_env(:plausible, Plausible.Insights.LLM, [])
    |> Keyword.get(:enabled, false)
  end

  # ==========================================================================
  # PRIVATE FUNCTIONS - Tier Access (P0 Fix)
  # ==========================================================================

  alias Plausible.Agency.Packaging

  # Check if organization's tier allows AI insights access
  defp check_tier_access(site) do
    org_id = site.organization_id || site.id  # Fallback for backward compat
    tier = Packaging.get_tier(org_id)
    
    if Packaging.has_feature?(tier, :ai_insights) do
      :ok
    else
      {:error, :upgrade_required}
    end
  end
end
