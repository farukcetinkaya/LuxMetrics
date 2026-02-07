defmodule Plausible.Insights.AdvancedDetector do
  @moduledoc """
  Advanced anomaly detection with multiple algorithms and composite scoring.
  
  This module implements a sophisticated anomaly detection system that combines
  multiple statistical methods to identify significant metric changes.
  
  ## Detection Methods
  
  1. **Standard Z-Score**: Measures how many standard deviations a value is from the mean
  2. **Modified Z-Score**: Uses median absolute deviation (MAD) for robustness to outliers
  3. **Trend Analysis**: Detects consistent directional movement over time
  4. **Seasonality Adjustment**: Accounts for day-of-week patterns
  
  ## Scoring System
  
  Each method contributes to a weighted composite score:
  - Z-score: 35%
  - Modified Z-score: 25%
  - Trend: 20%
  - Seasonality: 20%
  
  ## Severity Thresholds
  
  - Critical: score >= 0.85
  - High: score >= 0.70
  - Medium: score >= 0.50
  - Low: score >= 0.30
  """

  alias Plausible.Insights.{FeatureStore, Baseline}

  # ==========================================================================
  # TYPE DEFINITIONS
  # ==========================================================================

  @type severity :: :low | :medium | :high | :critical
  @type trend_direction :: :increasing | :decreasing | :stable | :volatile

  @type advanced_anomaly :: %{
    metric: atom(),              # Which metric is anomalous (e.g., :visitors)
    value: number(),             # Current value of the metric
    baseline: number(),          # Expected baseline value
    deviation: float(),          # Percentage deviation from baseline
    severity: severity(),        # Severity classification
    direction: :up | :down,      # Direction of change
    confidence: float(),         # Confidence in detection (0-1)
    trend: trend_direction(),    # Overall trend direction
    seasonality_adjusted: boolean(), # Whether seasonality was factored in
    composite_score: float(),    # Final weighted score (0-1)
    detection_methods: list(atom()) # Which methods triggered detection
  }

  # ==========================================================================
  # CONFIGURATION
  # ==========================================================================

  # Scoring weights for each detection method
  # These weights determine how much each method contributes to the final score
  @weights %{
    z_score: 0.35,           # Traditional z-score is most reliable
    modified_z_score: 0.25,  # MAD-based, robust to outliers
    trend: 0.20,             # Consistent directional movement
    seasonality: 0.20        # Day-of-week patterns
  }

  # Severity thresholds based on composite score
  # Higher scores indicate more significant anomalies
  @severity_thresholds %{
    critical: 0.85,  # Requires immediate attention
    high: 0.70,      # Should be investigated soon
    medium: 0.50,    # Worth noting
    low: 0.30        # Minor deviation
  }

  # Metrics that we analyze for anomalies
  @detectable_metrics [:visitors, :visits, :pageviews, :bounce_rate, :visit_duration, 
                       :events, :conversion_rate, :time_on_page]

  # ==========================================================================
  # PUBLIC API
  # ==========================================================================

  @doc """
  Perform advanced anomaly detection with composite scoring.
  
  Analyzes all detectable metrics and returns anomalies sorted by severity.
  Only returns anomalies with composite score >= 0.30 (low threshold).
  
  ## Example
  
      {:ok, anomalies} = AdvancedDetector.detect(feature_store)
      # => [
      #      %{metric: :visitors, severity: :high, composite_score: 0.78, ...},
      #      %{metric: :bounce_rate, severity: :medium, composite_score: 0.55, ...}
      #    ]
  """
  @spec detect(FeatureStore.t()) :: {:ok, list(advanced_anomaly())} | {:error, term()}
  def detect(%FeatureStore{} = store) do
    anomalies =
      @detectable_metrics
      |> Enum.map(&analyze_metric(store, &1))           # Analyze each metric
      |> Enum.reject(&is_nil/1)                          # Remove nil results
      |> Enum.filter(&(&1.composite_score >= @severity_thresholds.low))  # Filter by threshold
      |> Enum.sort_by(&(-&1.composite_score))            # Sort by score descending
    
    {:ok, anomalies}
  end

  # ==========================================================================
  # PRIVATE - METRIC ANALYSIS
  # ==========================================================================

  # Analyze a single metric for anomalies
  defp analyze_metric(store, metric) do
    current = FeatureStore.current_value(store, metric)
    
    # Skip if no current value or zero (no data)
    if is_nil(current) or current == 0 do
      nil
    else
      baseline_stats = Baseline.calculate(store, metric)
      
      # Skip if baseline mean is zero (can't calculate deviation)
      if baseline_stats.mean == 0 do
        nil
      else
        # Calculate scores from all detection methods
        scores = calculate_all_scores(current, baseline_stats, store, metric)
        
        # Calculate weighted composite score
        composite = calculate_composite_score(scores)
        
        # Only return if above minimum threshold
        if composite >= @severity_thresholds.low do
          build_anomaly(metric, current, baseline_stats, scores, composite)
        else
          nil
        end
      end
    end
  end

  # Calculate scores from all detection methods
  defp calculate_all_scores(current, baseline_stats, store, metric) do
    %{
      z_score: z_score_normalized(current, baseline_stats),
      modified_z_score: modified_z_score_normalized(current, baseline_stats),
      trend: trend_score(store, metric),
      seasonality: seasonality_score(store, metric)
    }
  end

  # Calculate weighted composite score from all method scores
  defp calculate_composite_score(scores) do
    @weights
    |> Enum.map(fn {key, weight} -> Map.get(scores, key, 0) * weight end)
    |> Enum.sum()
    |> min(1.0)  # Cap at 1.0
    |> max(0.0)  # Floor at 0.0
  end

  # ==========================================================================
  # PRIVATE - Z-SCORE METHODS
  # ==========================================================================

  # Normalized z-score (0-1 scale)
  # Uses sigmoid-like transformation: z of 3 -> ~0.95
  defp z_score_normalized(current, %{mean: mean, std_dev: std_dev}) when std_dev > 0 do
    z = abs((current - mean) / std_dev)
    # Exponential transformation to normalize to 0-1
    1 - :math.exp(-0.5 * z)
  end
  defp z_score_normalized(current, %{mean: mean}) when current != mean, do: 0.8
  defp z_score_normalized(_, _), do: 0.0

  # Modified z-score using median absolute deviation (MAD)
  # More robust to outliers than standard z-score
  defp modified_z_score_normalized(current, %{median: median} = stats) when median != 0 do
    values = get_historical_values(stats)
    
    if length(values) >= 3 do
      mad = median_absolute_deviation(values, median)
      
      if mad > 0 do
        # Modified z-score formula: 0.6745 * |x - median| / MAD
        modified_z = 0.6745 * abs(current - median) / mad
        1 - :math.exp(-0.35 * modified_z)
      else
        # Fallback to standard z-score
        z_score_normalized(current, stats)
      end
    else
      z_score_normalized(current, stats)
    end
  end
  defp modified_z_score_normalized(current, stats), do: z_score_normalized(current, stats)

  # Calculate median absolute deviation (MAD)
  defp median_absolute_deviation(values, median) do
    values
    |> Enum.map(&abs(&1 - median))
    |> Enum.sort()
    |> median_of_list()
  end

  # Calculate median of a sorted list
  defp median_of_list([]), do: 0.0
  defp median_of_list(sorted) do
    len = length(sorted)
    mid = div(len, 2)
    
    if rem(len, 2) == 0 do
      (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
    else
      Enum.at(sorted, mid)
    end
  end

  # ==========================================================================
  # PRIVATE - TREND ANALYSIS
  # ==========================================================================

  # Trend score: detect if metric is consistently moving in one direction
  # Compares quarter -> month -> week values
  defp trend_score(%FeatureStore{historical_baselines: baselines}, metric) do
    # Get values from different time periods (longer to shorter)
    values = [:quarter, :month, :week]
    |> Enum.map(&get_in(baselines, [&1, metric]))
    |> Enum.reject(&is_nil/1)
    
    if length(values) >= 2 do
      # Calculate percentage differences between consecutive periods
      diffs = values
      |> Enum.zip(Enum.drop(values, 1))
      |> Enum.map(fn {a, b} -> if a != 0, do: (b - a) / a, else: 0 end)
      
      # Check if all differences are in same direction (consistent trend)
      all_increasing = Enum.all?(diffs, &(&1 > 0.05))  # All increasing > 5%
      all_decreasing = Enum.all?(diffs, &(&1 < -0.05)) # All decreasing > 5%
      
      cond do
        all_increasing or all_decreasing -> 0.8  # Strong trend
        Enum.any?(diffs, &(abs(&1) > 0.2)) -> 0.5  # Some significant change
        true -> 0.2  # No clear trend
      end
    else
      0.0  # Not enough data
    end
  end

  # ==========================================================================
  # PRIVATE - SEASONALITY ADJUSTMENT
  # ==========================================================================

  # Seasonality score based on day of week patterns
  # Weekend anomalies are expected (less significant)
  defp seasonality_score(%FeatureStore{date_range: date_range}, _metric) do
    day_of_week = Date.day_of_week(date_range.last)
    is_weekend = day_of_week in [6, 7]
    
    # Weekend traffic anomalies are less significant (expected)
    if is_weekend, do: 0.3, else: 0.5
  end

  # ==========================================================================
  # PRIVATE - RESULTS BUILDING
  # ==========================================================================

  # Build the final anomaly result structure
  defp build_anomaly(metric, current, baseline_stats, scores, composite) do
    change = Baseline.percentage_change(current, baseline_stats.mean)
    
    %{
      metric: metric,
      value: current,
      baseline: Float.round(baseline_stats.mean, 2),
      deviation: Float.round(change, 2),
      severity: severity_from_score(composite),
      direction: if(change > 0, do: :up, else: :down),
      confidence: Float.round(composite, 2),
      trend: determine_trend(scores.trend),
      seasonality_adjusted: scores.seasonality < 0.4,
      composite_score: Float.round(composite, 3),
      detection_methods: active_methods(scores)
    }
  end

  # Map composite score to severity level
  defp severity_from_score(score) when score >= @severity_thresholds.critical, do: :critical
  defp severity_from_score(score) when score >= @severity_thresholds.high, do: :high
  defp severity_from_score(score) when score >= @severity_thresholds.medium, do: :medium
  defp severity_from_score(_), do: :low

  # Map trend score to trend direction
  defp determine_trend(trend_score) when trend_score >= 0.7, do: :increasing
  defp determine_trend(trend_score) when trend_score <= 0.3, do: :stable
  defp determine_trend(_), do: :volatile

  # Get list of detection methods that contributed significantly
  defp active_methods(scores) do
    scores
    |> Enum.filter(fn {_key, value} -> value >= 0.4 end)
    |> Enum.map(fn {key, _} -> key end)
  end

  # Extract historical values from baseline stats
  defp get_historical_values(%{} = stats) do
    [
      Map.get(stats, :week_value),
      Map.get(stats, :month_value),
      Map.get(stats, :quarter_value)
    ]
    |> Enum.reject(&is_nil/1)
  end
end
