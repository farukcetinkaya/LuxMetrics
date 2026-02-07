defmodule Plausible.Insights.FeatureStore do
  @moduledoc """
  Collects and normalizes metrics from ClickHouse for anomaly detection.
  Aggregates traffic, conversions, devices, referrers, and historical baselines.
  """

  use Plausible.ClickhouseRepo
  alias Plausible.Stats
  alias Plausible.Stats.Query

  @type t :: %__MODULE__{
          site: Plausible.Site.t(),
          date_range: Date.Range.t(),
          traffic_metrics: map(),
          conversion_metrics: map(),
          device_breakdown: map(),
          referrers: list(map()),
          historical_baselines: map()
        }

  defstruct [:site, :date_range, :traffic_metrics, :conversion_metrics, 
             :device_breakdown, :referrers, :historical_baselines]

  @traffic_metrics [:visitors, :visits, :pageviews, :bounce_rate, :visit_duration]
  @conversion_metrics [:events, :conversion_rate]

  @doc "Build feature store for a site and date range."
  @spec build(Plausible.Site.t(), Date.Range.t()) :: {:ok, t()} | {:error, term()}
  def build(site, date_range) do
    # Fetch metrics in parallel to reduce total latency
    tasks = [
      traffic: Task.async(fn -> fetch_traffic_metrics(site, date_range) end),
      conversions: Task.async(fn -> fetch_conversion_metrics(site, date_range) end),
      devices: Task.async(fn -> fetch_device_breakdown(site, date_range) end),
      referrers: Task.async(fn -> fetch_referrers(site, date_range) end),
      baselines: Task.async(fn -> calculate_baselines(site, date_range) end)
    ]

    # Await results with graceful timeout handling
    results = Enum.map(tasks, fn {key, task} -> 
      {key, safe_await(task, 15_000, key)} 
    end)
    |> Map.new()

    # Combine results
    with {:ok, traffic} <- results.traffic,
         {:ok, conversions} <- results.conversions,
         {:ok, devices} <- results.devices,
         {:ok, referrers} <- results.referrers,
         {:ok, baselines} <- results.baselines do
      {:ok, %__MODULE__{
        site: site,
        date_range: date_range,
        traffic_metrics: traffic,
        conversion_metrics: conversions,
        device_breakdown: devices,
        referrers: referrers,
        historical_baselines: baselines
      }}
    end
  end

  @doc "Get baseline value for metric and period (:week, :month, :quarter)."
  @spec baseline_for(t(), atom(), atom()) :: number() | nil
  def baseline_for(%__MODULE__{historical_baselines: baselines}, metric, period) do
    get_in(baselines, [period, metric])
  end

  @doc "Get current value for a metric."
  @spec current_value(t(), atom()) :: number() | nil
  def current_value(%__MODULE__{} = store, metric) when metric in @traffic_metrics do
    Map.get(store.traffic_metrics, metric)
  end

  def current_value(%__MODULE__{} = store, metric) when metric in @conversion_metrics do
    Map.get(store.conversion_metrics, metric)
  end

  def current_value(_, _), do: nil

  # Fetch traffic metrics from ClickHouse
  defp fetch_traffic_metrics(site, date_range) do
    query = build_query(site, date_range)

    case Stats.aggregate(site, query, @traffic_metrics) do
      %{results: results} ->
        metrics = results
        |> Enum.map(fn {metric, %{value: value}} -> {metric, value} end)
        |> Map.new()
        {:ok, metrics}

      error ->
        {:error, {:traffic_metrics_failed, error}}
    end
  end

  # Fetch conversion metrics (events, conversion rate)
  defp fetch_conversion_metrics(site, date_range) do
    query = build_query(site, date_range)

    case Stats.aggregate(site, query, @conversion_metrics) do
      %{results: results} ->
        metrics = results
        |> Enum.map(fn {metric, %{value: value}} -> {metric, value || 0} end)
        |> Map.new()
        {:ok, metrics}

      _ ->
        {:ok, %{events: 0, conversion_rate: 0}}
    end
  end

  # Fetch device breakdown (browser, OS, device type)
  defp fetch_device_breakdown(site, date_range) do
    query = build_query(site, date_range)

    breakdown = [:browser, :os, :device]
    |> Enum.map(fn dim -> {dim, fetch_dimension_breakdown(site, query, dim)} end)
    |> Map.new()

    {:ok, breakdown}
  end

  defp fetch_dimension_breakdown(site, query, dimension) do
    dimension_query = Query.set(query, dimensions: [to_string(dimension)])

    case Stats.breakdown(site, dimension_query, [:visitors], %{limit: 10}) do
      %{results: results} ->
        Enum.map(results, fn result ->
          %{name: get_dimension_value(result, dimension), visitors: get_metric_value(result, :visitors)}
        end)
      _ -> []
    end
  end

  # Fetch top referrers
  defp fetch_referrers(site, date_range) do
    query = build_query(site, date_range)
    referrer_query = Query.set(query, dimensions: ["visit:source"])

    case Stats.breakdown(site, referrer_query, [:visitors, :visits], %{limit: 10}) do
      %{results: results} ->
        referrers = Enum.map(results, fn result ->
          %{source: get_dimension_value(result, :source),
            visitors: get_metric_value(result, :visitors),
            visits: get_metric_value(result, :visits)}
        end)
        {:ok, referrers}

      _ -> {:ok, []}
    end
  end

  # Calculate historical baselines (week, month, quarter)
  defp calculate_baselines(site, date_range) do
    current_days = Date.diff(date_range.last, date_range.first) + 1

    baselines = [:week, :month, :quarter]
    |> Enum.map(fn period ->
      baseline_range = get_baseline_range(date_range.first, period, current_days)
      {period, fetch_baseline_metrics(site, baseline_range)}
    end)
    |> Map.new()

    {:ok, baselines}
  end

  defp get_baseline_range(end_date, :week, days), do: Date.range(Date.add(end_date, -(7 + days)), Date.add(end_date, -1))
  defp get_baseline_range(end_date, :month, days), do: Date.range(Date.add(end_date, -(30 + days)), Date.add(end_date, -1))
  defp get_baseline_range(end_date, :quarter, days), do: Date.range(Date.add(end_date, -(90 + days)), Date.add(end_date, -1))

  defp fetch_baseline_metrics(site, date_range) do
    query = build_query(site, date_range)
    all_metrics = @traffic_metrics ++ @conversion_metrics

    case Stats.aggregate(site, query, all_metrics) do
      %{results: results} ->
        results |> Enum.map(fn {m, %{value: v}} -> {m, v || 0} end) |> Map.new()
      _ -> %{}
    end
  end

  # Build query with proper error handling
  defp build_query(site, date_range) do
    params = %{"period" => "custom", "date" => "#{Date.to_iso8601(date_range.first)},#{Date.to_iso8601(date_range.last)}"}

    case Query.from(site, params) do
      {:ok, query} -> query
      {:error, _} ->
        %Plausible.Stats.Query{site: site, date_range: date_range, metrics: [], dimensions: [], filters: []}
    end
  end

  defp get_dimension_value(%{dimensions: [value | _]}, _), do: value
  defp get_dimension_value(_, _), do: "Unknown"

  defp get_metric_value(%{metrics: metrics}, metric) when is_list(metrics) do
    case metric do
      :visitors -> Enum.at(metrics, 0, 0)
      :visits -> Enum.at(metrics, 1, 0)
      _ -> 0
    end
  end
  defp get_metric_value(_, _), do: 0

  # Safe task await with timeout fallback
  defp safe_await(task, timeout, metric_key) do
    case Task.yield(task, timeout) || Task.shutdown(task) do
      {:ok, result} -> 
        result
      nil -> 
        require Logger
        Logger.warning("FeatureStore timeout fetching #{metric_key}")
        {:error, :timeout}
      {:exit, reason} ->
        require Logger
        Logger.error("FeatureStore task crashed for #{metric_key}: #{inspect(reason)}")
        {:error, :crash}
    end
  end
end
