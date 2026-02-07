defmodule Plausible.Insights.Baseline do
  @moduledoc """
  Statistical baseline calculations for anomaly detection.
  Calculates mean, std_dev, median, min, max from historical data.
  """

  alias Plausible.Insights.FeatureStore

  @type baseline_stats :: %{mean: float(), std_dev: float(), median: float(), min: number(), max: number()}

  @doc "Calculate baseline statistics for a metric."
  @spec calculate(FeatureStore.t(), atom()) :: baseline_stats()
  def calculate(%FeatureStore{} = store, metric) do
    values = get_historical_values(store, metric)

    %{
      mean: mean(values),
      std_dev: std_dev(values),
      median: median(values),
      min: Enum.min(values, fn -> 0 end),
      max: Enum.max(values, fn -> 0 end)
    }
  end

  @doc "Calculate z-score for a value. Z = (value - mean) / std_dev"
  @spec z_score(number(), baseline_stats()) :: float()
  def z_score(value, %{mean: mean, std_dev: std_dev}) when std_dev > 0, do: (value - mean) / std_dev
  def z_score(value, %{mean: mean}) when value != mean, do: if(value > mean, do: 3.0, else: -3.0)
  def z_score(_, _), do: 0.0

  @doc "Calculate percentage change from baseline."
  @spec percentage_change(number(), number()) :: float()
  def percentage_change(current, baseline) when baseline > 0, do: ((current - baseline) / baseline) * 100
  def percentage_change(current, 0) when current > 0, do: 100.0
  def percentage_change(_, _), do: 0.0

  @doc "Check if value is anomalous using IQR method (1.5 * IQR from Q1/Q3)."
  @spec iqr_anomaly?(number(), list(number())) :: boolean()
  def iqr_anomaly?(value, values) when length(values) >= 4 do
    sorted = Enum.sort(values)
    q1 = percentile(sorted, 25)
    q3 = percentile(sorted, 75)
    iqr = q3 - q1
    value < q1 - 1.5 * iqr or value > q3 + 1.5 * iqr
  end
  def iqr_anomaly?(_, _), do: false

  # Get values from historical baselines
  defp get_historical_values(%FeatureStore{historical_baselines: baselines}, metric) do
    [:week, :month, :quarter]
    |> Enum.map(fn period -> get_in(baselines, [period, metric]) end)
    |> Enum.reject(&is_nil/1)
  end

  defp mean([]), do: 0.0
  defp mean(values), do: Enum.sum(values) / length(values)

  defp std_dev(values) when length(values) < 2, do: 0.0
  defp std_dev(values) do
    avg = mean(values)
    variance = values |> Enum.map(&:math.pow(&1 - avg, 2)) |> Enum.sum() |> Kernel./(length(values) - 1)
    :math.sqrt(variance)
  end

  defp median([]), do: 0.0
  defp median(values) do
    sorted = Enum.sort(values)
    len = length(sorted)
    mid = div(len, 2)
    if rem(len, 2) == 0, do: (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2, else: Enum.at(sorted, mid)
  end

  defp percentile(sorted, p) do
    n = length(sorted)
    k = (p / 100) * (n - 1)
    f = floor(k)
    c = ceil(k)
    if f == c, do: Enum.at(sorted, trunc(k)), else: Enum.at(sorted, f) * (c - k) + Enum.at(sorted, c) * (k - f)
  end
end
