defmodule Plausible.Insights.PromptTemplates do
  @moduledoc """
  Prompt engineering for consistent LLM outputs.
  
  Provides structured prompts that guide the LLM to produce
  accurate, actionable analytics insights.
  """

  alias Plausible.Insights.FeatureStore

  @max_prompt_bytes 20_000

  @doc "Get the system prompt."
  @spec system_prompt() :: String.t()
  def system_prompt do
    """
    You are an expert web analytics consultant. Your goal is to analyze website metrics and provide clear, actionable insights in JSON format.
    
    Rules:
    1. Output strictly valid JSON.
    2. Focus on significant changes and their drivers.
    3. Be professional but concise.
    4. Do not invent data not present in the input.
    5. 'summary' should be a natural language paragraph.
    6. 'anomalies', 'causes', and 'actions' should be arrays of objects.

    Response format:
    {
      "summary": "A 2-3 sentence executive summary",
      "anomalies": [{"metric": "name", "description": "what happened", "severity": "high/medium/low"}],
      "causes": [{"description": "probable cause", "confidence": 0.0-1.0}],
      "actions": [{"title": "action", "priority": 1-3, "impact": "high/medium/low", "effort": "low/medium/high"}]
    }
    """
  end

  @doc "Build the full user prompt with all context data."
  @spec build_full_prompt(FeatureStore.t(), list(map()), list(map()), boolean()) :: String.t()
  def build_full_prompt(%FeatureStore{} = store, anomalies, causes, include_actions \\ true) do
    prompt = """
    ## Analytics Report: #{store.site.domain}
    Period: #{format_date_range(store.date_range)}

    ### Current Traffic Metrics
    #{format_traffic_metrics(store.traffic_metrics)}

    ### Conversion Metrics
    #{format_conversion_metrics(store.conversion_metrics)}

    ### Top Referrers
    #{format_referrers(store.referrers)}

    ### Device Breakdown
    #{format_device_breakdown(store.device_breakdown)}

    ### Historical Baselines
    #{format_baselines(store.historical_baselines)}

    ### Detected Anomalies
    #{format_anomalies(anomalies)}

    ### Probable Causes
    #{format_causes(causes)}

    ---

    Please analyze this data and provide:
    1. An executive summary (2-3 sentences)
    2. Refined anomaly descriptions for non-technical readers
    3. Clear explanations of probable causes
    #{if include_actions, do: "4. Three prioritized growth actions", else: ""}

    Respond in JSON format as specified.
    """

    # Truncate if too long
    if byte_size(prompt) > @max_prompt_bytes do
      build_truncated_prompt(store, anomalies, causes, include_actions)
    else
      prompt
    end
  end

  # Truncated version for large data sets
  defp build_truncated_prompt(%FeatureStore{} = store, anomalies, causes, include_actions) do
    """
    ## Analytics Report: #{store.site.domain}
    Period: #{format_date_range(store.date_range)}

    ### Key Metrics
    #{format_traffic_metrics(store.traffic_metrics)}

    ### Detected Anomalies (Top 3)
    #{anomalies |> Enum.take(3) |> format_anomalies()}

    ### Probable Causes (Top 3)
    #{causes |> Enum.take(3) |> format_causes()}

    Provide:
    1. Executive summary
    2. Refined anomaly descriptions
    #{if include_actions, do: "3. Three prioritized actions", else: ""}

    Respond in JSON format.
    """
  end

  @doc "Build prompt for funnel analysis."
  def build_funnel_prompt(funnel_data) do
    """
    ## Funnel Analysis
    
    ### Funnel Steps
    #{format_funnel_steps(funnel_data.steps)}
    
    ### Identified Drop-offs
    #{format_drop_offs(funnel_data.drop_offs)}
    
    ### Hypotheses
    #{format_hypotheses(funnel_data.hypotheses)}
    
    Analyze the above conversion funnel.
    1. Identify the most critical leak.
    2. Suggest 3 specific UI/UX improvements to reduce abandonment.
    3. Estimate potential conversion lift for each improvement.
    
    Respond in JSON:
    {
      "summary": "analysis summary",
      "recommendations": [{"title": "...", "description": "...", "impact": "high/medium/low", "predicted_lift": 0.0}]
    }
    """
  end

  @doc "Build prompt for attribution analysis."
  def build_attribution_prompt(attribution_data) do
    """
    ## Marketing Attribution Analysis
    
    ### Channel Performance
    #{format_attribution_channels(attribution_data.channel_performance)}
    
    Analyze the ROI and performance of these channels.
    1. Identify underperforming channels burning budget.
    2. Identify high-potential channels for scaling.
    3. Recommend specific budget reallocations.
    
    Respond in JSON:
    {
      "summary": "analysis summary",
      "budget_recommendations": [{"channel": "...", "action": "increase/decrease/maintain", "reason": "..."}]
    }
    """
  end

  defp format_funnel_steps(steps) do
    steps
    |> Enum.map(fn s -> "- #{s.name}: #{s.visitors} visitors -> #{s.conversions} conversions" end)
    |> Enum.join("\n")
  end

  defp format_drop_offs(drop_offs) do
    drop_offs
    |> Enum.map(fn d -> "- #{d.from_step} -> #{d.to_step}: #{d.rate * 100}% drop-off (#{d.severity})" end)
    |> Enum.join("\n")
  end

  defp format_hypotheses(hypotheses) do
    hypotheses
    |> Enum.take(5)
    |> Enum.map(fn h -> "- [#{h.type}] #{h.description} (#{h.confidence} confidence)" end)
    |> Enum.join("\n")
  end

  defp format_attribution_channels(channels) do
    channels
    |> Enum.take(10)
    |> Enum.map(fn c -> "- #{c.channel}: ROI #{c.roi}%, Cost $#{c.cost}, Rev $#{c.revenue}" end)
    |> Enum.join("\n")
  end

  defp format_date_range(date_range) do
    "#{date_range.first} to #{date_range.last}"
  end

  defp format_traffic_metrics(nil), do: "No traffic data available"
  defp format_traffic_metrics(metrics) when map_size(metrics) == 0, do: "No traffic data available"

  defp format_traffic_metrics(metrics) do
    metrics
    |> Enum.map(fn {key, value} -> "- #{format_metric_name(key)}: #{format_value(key, value)}" end)
    |> Enum.join("\n")
  end

  defp format_conversion_metrics(nil), do: "No conversion data available"
  defp format_conversion_metrics(metrics) when map_size(metrics) == 0, do: "No conversion data"

  defp format_conversion_metrics(metrics) do
    metrics
    |> Enum.map(fn {key, value} -> "- #{format_metric_name(key)}: #{format_value(key, value)}" end)
    |> Enum.join("\n")
  end

  defp format_referrers(nil), do: "No referrer data"
  defp format_referrers([]), do: "No referrer data"

  defp format_referrers(referrers) do
    referrers
    |> Enum.take(5)
    |> Enum.with_index(1)
    |> Enum.map(fn {ref, idx} ->
      "#{idx}. #{Map.get(ref, :source, "Direct")}: #{Map.get(ref, :visitors, 0)} visitors"
    end)
    |> Enum.join("\n")
  end

  defp format_device_breakdown(nil), do: "No device data"
  defp format_device_breakdown(breakdown) when map_size(breakdown) == 0, do: "No device data"

  defp format_device_breakdown(breakdown) do
    breakdown
    |> Enum.map(fn {category, items} ->
      items_str = items
        |> Enum.take(3)
        |> Enum.map(fn item -> "  - #{Map.get(item, :name, "Unknown")}: #{Map.get(item, :visitors, 0)}" end)
        |> Enum.join("\n")
      
      "#{format_metric_name(category)}:\n#{items_str}"
    end)
    |> Enum.join("\n\n")
  end

  defp format_baselines(nil), do: "No historical baselines available"
  defp format_baselines(baselines) when map_size(baselines) == 0, do: "No historical baselines"

  defp format_baselines(baselines) do
    baselines
    |> Enum.map(fn {period, metrics} ->
      metrics_str = metrics
        |> Enum.take(4)
        |> Enum.map(fn {k, v} -> "  - #{format_metric_name(k)}: #{format_value(k, v)}" end)
        |> Enum.join("\n")
      
      "**#{period} baseline:**\n#{metrics_str}"
    end)
    |> Enum.join("\n\n")
  end

  defp format_anomalies([]), do: "No anomalies detected"

  defp format_anomalies(anomalies) do
    anomalies
    |> Enum.with_index(1)
    |> Enum.map(fn {a, idx} ->
      direction = if a.direction == :up, do: "increased", else: "decreased"
      "#{idx}. **#{format_metric_name(a.metric)}** #{direction} by #{abs(a.deviation)}% (#{a.severity} severity)"
    end)
    |> Enum.join("\n")
  end

  defp format_causes([]), do: "No probable causes identified"

  defp format_causes(causes) do
    causes
    |> Enum.with_index(1)
    |> Enum.map(fn {c, idx} ->
      confidence_pct = round(c.confidence * 100)
      "#{idx}. #{c.description} (#{confidence_pct}% confidence)"
    end)
    |> Enum.join("\n")
  end

  defp format_metric_name(metric) do
    metric
    |> to_string()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  defp format_value(:bounce_rate, value) when is_number(value), do: "#{round(value)}%"
  defp format_value(:conversion_rate, value) when is_number(value), do: "#{Float.round(value * 1.0, 2)}%"
  defp format_value(:visit_duration, value) when is_number(value), do: "#{round(value)}s"
  defp format_value(_, value) when is_number(value), do: format_number(value)
  defp format_value(_, value), do: to_string(value)

  defp format_number(n) when n >= 1_000_000, do: "#{Float.round(n / 1_000_000, 1)}M"
  defp format_number(n) when n >= 1_000, do: "#{Float.round(n / 1_000, 1)}K"
  defp format_number(n), do: to_string(round(n))
end
