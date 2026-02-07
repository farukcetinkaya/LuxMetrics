defmodule PlausibleWeb.Api.InsightsController do
  @moduledoc """
  REST API controller for AI-powered analytics insights.
  
  Provides endpoints for generating anomaly detection, cause analysis,
  and LLM-powered recommendations.
  
  ## Endpoints
  
  - `GET /api/stats/:domain/insights` - Generate insights
  - `GET /api/stats/:domain/insights/usage` - Rate limit usage
  - `GET /api/stats/:domain/insights/metrics` - Performance metrics
  - `POST /api/stats/:domain/insights/refresh` - Force refresh
  
  ## Rate Limiting
  
  All endpoints are rate limited. Response headers include:
  - `X-RateLimit-Remaining` - Requests left in current window
  - `X-Cache-Status` - HIT or MISS
  - `Retry-After` - Seconds until retry (on 429)
  
  ## Authentication
  
  Uses same auth as other stats endpoints (requires site access).
  """

  use PlausibleWeb, :controller
  use Plausible.Repo
  use PlausibleWeb.Plugs.ErrorHandler

  alias Plausible.Insights

  # ==========================================================================
  # PLUGS
  # ==========================================================================

  # Check if insights feature is enabled before processing
  plug :validate_insights_enabled
  
  # Add CORS headers for rate limit exposure
  plug :set_cors_headers

  # ==========================================================================
  # ACTIONS
  # ==========================================================================

  @doc """
  GET /api/stats/:domain/insights
  
  Returns AI-powered analytics insights for the specified site.
  
  ## Query Parameters
  
  - `period` - Time period: "7d", "14d", "30d", "month", "custom" (default: "7d")
  - `from` / `to` - Date range for custom period (ISO 8601 format)
  - `include_actions` - Include growth recommendations: "true"/"false" (default: true)
  - `force_refresh` - Skip cache: "true"/"false" (default: false)
  - `llm` - Use LLM for summary: "true"/"false" (default: true)
  
  ## Response Headers
  
  - `X-RateLimit-Remaining` - Remaining requests
  - `X-Cache-Status` - HIT if served from cache, MISS otherwise
  
  ## Example Response
  
  ```json
  {
    "summary": "Your traffic dropped 23% this week...",
    "anomalies": [
      {"metric": "visitors", "value": 1234, "deviation": -22.5, "severity": "high"}
    ],
    "causes": [
      {"description": "Mobile traffic from Google decreased", "confidence": 0.85}
    ],
    "actions": [
      {"title": "Audit Traffic Sources", "priority": 1, "impact": "high"}
    ],
    "metadata": {"cached": true, "processing_time_ms": 145}
  }
  ```
  """
  def index(conn, params) do
    site = conn.assigns[:site]
    user_id = get_user_id(conn)
    
    # Extract org_id for budget tracking (P1 fix)
    org_id = site.organization_id || site.id

    # Build options from query params
    opts = build_opts(params) ++ [
      user_id: user_id, 
      organization_id: org_id,
      send_alerts: false
    ]

    # Generate insights
    with {:ok, date_range} <- parse_date_range(params),
         {:ok, insights} <- Insights.generate(site, date_range, opts) do
      conn
      |> add_cache_headers(insights)
      |> add_rate_limit_headers(site)
      |> json(format_response(insights))
    else
      # Handle rate limiting (429 Too Many Requests)
      {:error, {:rate_limited, retry_after}} ->
        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("Retry-After", Integer.to_string(retry_after))
        |> put_resp_header("X-RateLimit-Remaining", "0")
        |> json(%{
          error: "Rate limit exceeded",
          retry_after: retry_after,
          message: "Too many insight requests. Please try again in #{retry_after} seconds."
        })

      # Handle bad request (invalid params)
      {:error, message} when is_binary(message) ->
        conn
        |> put_status(:bad_request)
        |> json(%{error: message, code: "INVALID_REQUEST"})

      # Handle LLM disabled (fallback to static)
      {:error, :llm_disabled} ->
        {:ok, date_range} = parse_date_range(params)
        {:ok, insights} = Insights.generate(site, date_range, llm_enabled: false)
        
        conn
        |> add_cache_headers(insights)
        |> json(format_response(insights))

      # Handle other errors
      {:error, reason} ->
        Logger.error("Failed to generate insights: #{inspect(reason)}")
        conn
        |> put_status(:internal_server_error)
        |> json(%{
          error: "Failed to generate insights",
          code: "GENERATION_FAILED",
          details: "Please try again later. If the issue persists, contact support."
        })
    end
  end

  @doc """
  GET /api/stats/:domain/insights/usage
  
  Returns usage statistics for the insights API.
  
  Useful for client-side rate limit tracking.
  
  ## Response
  
  ```json
  {
    "domain": "example.com",
    "rate_limits": {
      "requests_per_minute": {"used": 5, "limit": 60, "remaining": 55}
    }
  }
  ```
  """
  def usage(conn, _params) do
    site = conn.assigns[:site]
    stats = Insights.usage_stats(site.domain)
    
    json(conn, %{
      domain: site.domain,
      rate_limits: format_usage(stats.rate_limits),
      cache: stats.cache
    })
  end

  @doc """
  GET /api/stats/:domain/insights/metrics
  
  Returns performance metrics for the insights API.
  
  ## Response
  
  ```json
  {
    "status": "ok",
    "metrics": {
      "generations": {"total": 1000, "cache_hits": 850, "hit_rate": 0.85},
      "llm": {"total_calls": 150, "estimated_cost_usd": 0.0234}
    }
  }
  ```
  """
  def metrics(conn, _params) do
    metrics = Plausible.Insights.Metrics.get_all()
    
    json(conn, %{
      status: "ok",
      metrics: metrics
    })
  end

  @doc """
  POST /api/stats/:domain/insights/refresh
  
  Force refresh insights for a site, bypassing cache.
  Supports Idempotency-Key header to prevent duplicate processing.
  """
  def refresh(conn, params) do
    # Simple idempotency check via cache
    idempotency_key = get_req_header(conn, "idempotency-key") |> List.first()
    
    if idempotency_key && Plausible.Insights.Cache.get_idempotency(idempotency_key) do
      conn |> put_status(:ok) |> json(Plausible.Insights.Cache.get_idempotency(idempotency_key))
    else
      process_refresh(conn, params, idempotency_key)
    end
  end

  defp process_refresh(conn, params, idempotency_key) do
    site = conn.assigns[:site]
    opts = build_opts(params) ++ [force_refresh: true]
    
    with {:ok, date_range} <- parse_date_range(params),
         {:ok, insights} <- Insights.generate(site, date_range, opts) do
      
      # Save result for idempotency if key provided
      if idempotency_key do
        Plausible.Insights.Cache.put_idempotency(idempotency_key, format_response(insights))
      end

      conn
      |> put_status(:created)
      |> json(format_response(insights))
    else
      {:error, {:rate_limited, retry_after}} ->
        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("Retry-After", Integer.to_string(retry_after))
        |> json(%{error: "Rate limit exceeded", retry_after: retry_after})

      {:error, reason} ->
        conn
        |> put_status(:internal_server_error)
        |> json(%{error: "Refresh failed", details: inspect(reason)})
    end
  end

  @doc """
  POST /api/stats/:domain/insights/funnel
  
  Analyze conversion funnel and generate UI/UX recommendations.
  
  ## Request Body
  
  ```json
  {
    "steps": [
      {"name": "Landing", "url": "/", "visitors": 10000, "conversions": 8000},
      {"name": "Signup", "url": "/signup", "visitors": 8000, "conversions": 3000},
      {"name": "Checkout", "url": "/checkout", "visitors": 3000, "conversions": 1500}
    ],
    "segments": [{"name": "Mobile", "size": 4000, "conversion_rate": 0.12}]
  }
  ```
  """
  def analyze_funnel(conn, params) do
    steps = parse_funnel_steps(params["steps"] || [])
    segments = parse_segments(params["segments"] || [])
    historical = params["historical_data"] || %{}
    
    site = conn.assigns[:site]
    org_id = site.organization_id || site.id
    llm_enabled = Map.get(params, "llm", "true") == "true"

    opts = %{
      historical_data: historical,
      organization_id: org_id,
      site_id: site.id,
      llm_enabled: llm_enabled 
    }

    case Plausible.Insights.FunnelAnalyzer.analyze(steps, segments, opts) do
      {:ok, result} ->
        json(conn, %{
          status: "ok",
          funnel_summary: result.funnel_summary,
          drop_offs: result.drop_offs,
          hypotheses: result.hypotheses,
          recommendations: result.recommendations,
          impact_predictions: result.impact_predictions
        })

      {:error, reason} ->
        Logger.warning("Funnel analysis failed: #{inspect(reason)}")
        conn
        |> put_status(:bad_request)
        |> json(%{error: "Funnel analysis failed", details: inspect(reason)})
    end
  end

  defp parse_funnel_steps(steps) when is_list(steps) do
    Enum.map(steps, fn step ->
      %{
        name: step["name"] || "Step",
        url: step["url"] || "/",
        visitors: step["visitors"] || 0,
        conversions: step["conversions"] || 0
      }
    end)
  end
  defp parse_funnel_steps(_), do: []

  defp parse_segments(segments) when is_list(segments) do
    Enum.map(segments, fn seg ->
      %{
        name: seg["name"] || "Segment",
        size: seg["size"] || 0,
        conversion_rate: seg["conversion_rate"] || 0.0
      }
    end)
  end
  defp parse_segments(_), do: []

  @doc """
  POST /api/stats/:domain/insights/attribution
  
  Analyze marketing channels and generate ROI/budget recommendations.
  """
  def analyze_attribution(conn, params) do
    channels = parse_channels(params["channels"] || [])
    
    site = conn.assigns[:site]
    org_id = site.organization_id || site.id
    llm_enabled = Map.get(params, "llm", "true") == "true"
    
    opts = %{
      total_budget: params["total_budget"],
      organization_id: org_id,
      site_id: site.id,
      llm_enabled: llm_enabled
    }

    case Plausible.Insights.AttributionAnalyzer.analyze(channels, opts) do
      {:ok, result} ->
        json(conn, %{
          status: "ok",
          summary: result.summary,
          channel_performance: result.channel_performance,
          top_performers: result.top_performers,
          underperformers: result.underperformers,
          budget_recommendations: result.budget_recommendations,
          insights: result.attribution_insights
        })

      {:error, reason} ->
        conn
        |> put_status(:bad_request)
        |> json(%{error: "Attribution analysis failed", details: inspect(reason)})
    end
  end

  defp parse_channels(channels) when is_list(channels) do
    Enum.map(channels, fn ch ->
      %{
        source: ch["utm_source"] || ch["source"] || "direct",
        medium: ch["utm_medium"] || ch["medium"] || "none",
        campaign: ch["utm_campaign"] || ch["campaign"],
        visitors: ch["visitors"] || 0,
        conversions: ch["conversions"] || 0,
        revenue: (ch["revenue"] || 0) / 1,
        cost: (ch["cost"] || 0) / 1
      }
    end)
  end
  defp parse_channels(_), do: []

  # ==========================================================================
  # PLUGS IMPLEMENTATION
  # ==========================================================================

  # Check if insights feature is enabled
  defp validate_insights_enabled(conn, _opts) do
    if Insights.enabled?() do
      conn
    else
      conn
      |> put_status(:not_found)
      |> json(%{
        error: "Insights feature is not enabled",
        code: "FEATURE_DISABLED",
        message: "Enable insights by setting INSIGHTS_ENABLED=true"
      })
      |> halt()
    end
  end

  # Expose rate limit headers via CORS
  defp set_cors_headers(conn, _opts) do
    conn
    |> put_resp_header("Access-Control-Expose-Headers", "X-RateLimit-Remaining, X-Cache-Status, Retry-After")
  end

  # ==========================================================================
  # PRIVATE - DATE RANGE PARSING
  # ==========================================================================

  # Parse date range from query params
  defp parse_date_range(params) do
    period = Map.get(params, "period", "7d")

    case period do
      "7d" ->
        today = Date.utc_today()
        {:ok, Date.range(Date.add(today, -6), today)}

      "14d" ->
        today = Date.utc_today()
        {:ok, Date.range(Date.add(today, -13), today)}

      "30d" ->
        today = Date.utc_today()
        {:ok, Date.range(Date.add(today, -29), today)}

      "month" ->
        today = Date.utc_today()
        first = Date.beginning_of_month(today)
        {:ok, Date.range(first, today)}

      "custom" ->
        parse_custom_range(params)

      _ ->
        {:error, "Invalid period. Use: 7d, 14d, 30d, month, or custom"}
    end
  end

  # Parse custom date range from "from" and "to" params
  defp parse_custom_range(%{"from" => from, "to" => to}) do
    with {:ok, from_date} <- Date.from_iso8601(from),
         {:ok, to_date} <- Date.from_iso8601(to) do
      cond do
        Date.compare(from_date, to_date) == :gt ->
          {:error, "'from' date must be before or equal to 'to' date"}
        
        Date.diff(to_date, from_date) > 365 ->
          {:error, "Date range cannot exceed 365 days"}
        
        true ->
          {:ok, Date.range(from_date, to_date)}
      end
    else
      _ -> {:error, "Invalid date format. Use ISO 8601 (YYYY-MM-DD)"}
    end
  end

  # Parse custom range from single "date" param (7 days ending on date)
  defp parse_custom_range(%{"date" => date}) do
    case Date.from_iso8601(date) do
      {:ok, end_date} ->
        {:ok, Date.range(Date.add(end_date, -6), end_date)}

      _ ->
        {:error, "Invalid date format. Use ISO 8601 (YYYY-MM-DD)"}
    end
  end

  defp parse_custom_range(_) do
    {:error, "Custom period requires 'from' and 'to' or 'date' parameters"}
  end

  # ==========================================================================
  # PRIVATE - OPTIONS & FORMATTING
  # ==========================================================================

  # Build options map from query params
  defp build_opts(params) do
    [
      include_actions: Map.get(params, "include_actions", "true") == "true",
      force_refresh: Map.get(params, "force_refresh", "false") == "true",
      llm_enabled: Map.get(params, "llm", "true") == "true"
    ]
  end

  # Get user ID from connection assigns
  defp get_user_id(conn) do
    case conn.assigns[:current_user] do
      %{id: id} -> id
      _ -> nil
    end
  end

  # Add cache status header
  defp add_cache_headers(conn, insights) do
    cache_status = if get_in(insights, [:metadata, :cached]), do: "HIT", else: "MISS"
    
    conn
    |> put_resp_header("X-Cache-Status", cache_status)
    |> put_resp_header("Cache-Control", "private, max-age=300")
  end

  # Add rate limit remaining header
  defp add_rate_limit_headers(conn, site) do
    usage = Insights.usage_stats(site.domain)
    remaining = max(0, usage.rate_limits.minute.limit - usage.rate_limits.minute.used)
    
    put_resp_header(conn, "X-RateLimit-Remaining", Integer.to_string(remaining))
  end

  # Format response for JSON
  defp format_response(insights) do
    %{
      summary: insights.summary,
      anomalies: insights.anomalies,
      causes: insights.causes,
      actions: insights.actions,
      metadata: Map.get(insights, :metadata, %{})
    }
  end

  # Format usage stats for JSON
  defp format_usage(rate_limits) do
    %{
      requests_per_minute: %{
        used: rate_limits.minute.used,
        limit: rate_limits.minute.limit,
        remaining: max(0, rate_limits.minute.limit - rate_limits.minute.used)
      },
      requests_per_hour: %{
        used: rate_limits.hour.used,
        limit: rate_limits.hour.limit,
        remaining: max(0, rate_limits.hour.limit - rate_limits.hour.used)
      },
      requests_per_day: %{
        used: rate_limits.day.used,
        limit: rate_limits.day.limit,
        remaining: max(0, rate_limits.day.limit - rate_limits.day.used)
      }
    }
  end
end
