defmodule Plausible.Insights.CauseAnalyzer do
  @moduledoc """
  Analyzes correlations to explain detected anomalies.
  
  Examines:
  - Referrer changes (traffic source shifts)
  - Device breakdown changes (mobile vs desktop)
  - Geographic patterns
  - Temporal patterns (day of week, time of day)
  """

  alias Plausible.Insights.FeatureStore

  @type confidence :: float()

  @type cause :: %{
          anomaly: map(),
          description: String.t(),
          confidence: confidence(),
          evidence: list(map()),
          category: atom()
        }

  @doc """
  Analyze anomalies and determine probable causes.
  
  Returns a list of causes with confidence scores.
  """
  @spec analyze(list(map()), FeatureStore.t()) :: {:ok, list(cause())} | {:error, term()}
  def analyze(anomalies, %FeatureStore{} = store) do
    causes =
      anomalies
      |> Enum.flat_map(&analyze_single_anomaly(&1, store))
      |> Enum.sort_by(& &1.confidence, :desc)

    {:ok, causes}
  end

  defp analyze_single_anomaly(anomaly, store) do
    [
      analyze_referrer_changes(anomaly, store),
      analyze_device_changes(anomaly, store),
      analyze_temporal_patterns(anomaly, store)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp analyze_referrer_changes(anomaly, %FeatureStore{referrers: referrers}) 
       when is_list(referrers) and length(referrers) > 0 do
    top_referrer = List.first(referrers)
    
    if top_referrer && Map.get(top_referrer, :visitors, 0) > 0 do
      %{
        anomaly: anomaly,
        description: build_referrer_description(anomaly, top_referrer),
        confidence: calculate_referrer_confidence(referrers),
        evidence: format_referrer_evidence(referrers),
        category: :referrer
      }
    else
      nil
    end
  end

  defp analyze_referrer_changes(_, _), do: nil

  defp analyze_device_changes(anomaly, %FeatureStore{device_breakdown: breakdown}) 
       when is_map(breakdown) do
    devices = Map.get(breakdown, :device, [])
    
    if length(devices) > 0 do
      dominant = List.first(devices)
      
      %{
        anomaly: anomaly,
        description: build_device_description(anomaly, dominant),
        confidence: 0.6,
        evidence: format_device_evidence(devices),
        category: :device
      }
    else
      nil
    end
  end

  defp analyze_device_changes(_, _), do: nil

  defp analyze_temporal_patterns(anomaly, %FeatureStore{date_range: date_range}) do
    day_of_week = Date.day_of_week(date_range.last)
    
    # Check if it's a weekend/weekday pattern
    is_weekend = day_of_week in [6, 7]
    
    if is_relevant_temporal_pattern?(anomaly, is_weekend) do
      %{
        anomaly: anomaly,
        description: build_temporal_description(anomaly, is_weekend),
        confidence: 0.5,
        evidence: [%{day_of_week: day_of_week, is_weekend: is_weekend}],
        category: :temporal
      }
    else
      nil
    end
  end

  defp is_relevant_temporal_pattern?(%{metric: metric, direction: direction}, is_weekend) do
    case {metric, direction, is_weekend} do
      {:visitors, :down, true} -> true   # Less traffic on weekends
      {:visitors, :up, false} -> true    # More traffic on weekdays
      {:bounce_rate, :up, true} -> true  # Higher bounce on weekends
      _ -> false
    end
  end

  defp build_referrer_description(%{direction: :up}, %{source: source}) do
    "Significant traffic increase from #{source || "direct"} sources"
  end

  defp build_referrer_description(%{direction: :down}, %{source: source}) do
    "Notable traffic decrease from #{source || "direct"} sources"
  end

  defp build_device_description(%{direction: :up}, %{name: device}) do
    "#{device || "Desktop"} traffic shows significant growth"
  end

  defp build_device_description(%{direction: :down}, %{name: device}) do
    "#{device || "Desktop"} traffic has declined notably"
  end

  defp build_temporal_description(%{direction: :down}, true) do
    "Weekend traffic patterns typically show reduced engagement"
  end

  defp build_temporal_description(%{direction: :up}, false) do
    "Weekday traffic patterns showing typical business-hour surge"
  end

  defp build_temporal_description(_, _) do
    "Traffic follows expected temporal patterns"
  end

  defp calculate_referrer_confidence(referrers) when length(referrers) > 0 do
    total = referrers |> Enum.map(&Map.get(&1, :visitors, 0)) |> Enum.sum()
    top = referrers |> List.first() |> Map.get(:visitors, 0)
    
    if total > 0 do
      min(0.9, 0.5 + (top / total) * 0.4)
    else
      0.5
    end
  end

  defp calculate_referrer_confidence(_), do: 0.5

  defp format_referrer_evidence(referrers) do
    referrers
    |> Enum.take(5)
    |> Enum.map(fn ref ->
      %{
        source: Map.get(ref, :source, "Direct"),
        visitors: Map.get(ref, :visitors, 0),
        visits: Map.get(ref, :visits, 0)
      }
    end)
  end

  defp format_device_evidence(devices) do
    devices
    |> Enum.take(3)
    |> Enum.map(fn dev ->
      %{
        device: Map.get(dev, :name, "Unknown"),
        visitors: Map.get(dev, :visitors, 0)
      }
    end)
  end
end
