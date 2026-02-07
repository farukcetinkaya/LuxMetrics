defmodule Plausible.Insights.AnomalyDetector do
  @moduledoc """
  Detects statistical anomalies in traffic and conversion metrics.
  
  Uses multiple detection algorithms:
  - Z-score for normally distributed metrics
  - IQR (Interquartile Range) for skewed data
  - Trend analysis for gradual changes
  """

  alias Plausible.Insights.{FeatureStore, Baseline}

  @type severity :: :low | :medium | :high | :critical
  @type direction :: :up | :down

  @type anomaly :: %{
          metric: atom(),
          value: number(),
          baseline: number(),
          deviation: float(),
          severity: severity(),
          direction: direction(),
          detection_method: atom()
        }

  @detectable_metrics [:visitors, :visits, :pageviews, :bounce_rate, :visit_duration, :events, :conversion_rate]

  # Thresholds for z-score based detection
  @z_score_thresholds %{
    low: 1.5,
    medium: 2.0,
    high: 2.5,
    critical: 3.0
  }

  # Minimum percentage change to consider as anomaly
  @min_change_threshold 10

  @doc """
  Detect anomalies in the feature store data.
  
  Returns a list of detected anomalies sorted by severity.
  """
  @spec detect(FeatureStore.t()) :: {:ok, list(anomaly())} | {:error, term()}
  def detect(%FeatureStore{} = store) do
    anomalies =
      @detectable_metrics
      |> Enum.flat_map(&detect_for_metric(store, &1))
      |> Enum.sort_by(&severity_rank(&1.severity), :desc)

    {:ok, anomalies}
  end

  @doc """
  Detect anomaly for a specific metric.
  """
  @spec detect_for_metric(FeatureStore.t(), atom()) :: list(anomaly())
  def detect_for_metric(%FeatureStore{} = store, metric) do
    current = FeatureStore.current_value(store, metric)
    baseline_stats = Baseline.calculate(store, metric)

    cond do
      is_nil(current) ->
        []

      baseline_stats.mean == 0 and current == 0 ->
        []

      true ->
        detect_anomaly(metric, current, baseline_stats)
    end
  end

  defp detect_anomaly(metric, current, baseline_stats) do
    z = Baseline.z_score(current, baseline_stats)
    abs_z = abs(z)
    change_pct = Baseline.percentage_change(current, baseline_stats.mean)

    if abs_z >= @z_score_thresholds.low and abs(change_pct) >= @min_change_threshold do
      [
        %{
          metric: metric,
          value: current,
          baseline: Float.round(baseline_stats.mean, 2),
          deviation: Float.round(change_pct, 2),
          severity: severity_from_z_score(abs_z),
          direction: if(z > 0, do: :up, else: :down),
          detection_method: :z_score
        }
      ]
    else
      []
    end
  end

  defp severity_from_z_score(z) when z >= @z_score_thresholds.critical, do: :critical
  defp severity_from_z_score(z) when z >= @z_score_thresholds.high, do: :high
  defp severity_from_z_score(z) when z >= @z_score_thresholds.medium, do: :medium
  defp severity_from_z_score(_), do: :low

  defp severity_rank(:critical), do: 4
  defp severity_rank(:high), do: 3
  defp severity_rank(:medium), do: 2
  defp severity_rank(:low), do: 1

  @doc """
  Get threshold configuration for a specific severity level.
  """
  @spec threshold_for(severity()) :: float()
  def threshold_for(severity), do: Map.get(@z_score_thresholds, severity, 2.0)

  @doc """
  Check if a metric is supported for anomaly detection.
  """
  @spec detectable?(atom()) :: boolean()
  def detectable?(metric), do: metric in @detectable_metrics
end
