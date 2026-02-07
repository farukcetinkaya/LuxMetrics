defmodule Plausible.Insights.BaselineTest do
  use ExUnit.Case, async: true

  alias Plausible.Insights.{Baseline, FeatureStore}

  describe "calculate/2" do
    test "calculates baseline statistics for a metric" do
      store = build_feature_store(%{
        historical_baselines: %{
          week: %{visitors: 100},
          month: %{visitors: 120},
          quarter: %{visitors: 110}
        }
      })

      stats = Baseline.calculate(store, :visitors)

      assert stats.mean == 110.0
      assert stats.min == 100
      assert stats.max == 120
      assert is_float(stats.std_dev)
      assert is_float(stats.median)
    end

    test "returns zero stats for missing metric" do
      store = build_feature_store(%{historical_baselines: %{}})

      stats = Baseline.calculate(store, :visitors)

      assert stats.mean == 0.0
      assert stats.std_dev == 0.0
    end
  end

  describe "z_score/2" do
    test "calculates positive z-score for above-average value" do
      stats = %{mean: 100.0, std_dev: 10.0}
      
      z = Baseline.z_score(120, stats)
      
      assert z == 2.0
    end

    test "calculates negative z-score for below-average value" do
      stats = %{mean: 100.0, std_dev: 10.0}
      
      z = Baseline.z_score(80, stats)
      
      assert z == -2.0
    end

    test "returns 0 for average value" do
      stats = %{mean: 100.0, std_dev: 10.0}
      
      z = Baseline.z_score(100, stats)
      
      assert z == 0.0
    end

    test "handles zero std_dev" do
      stats = %{mean: 100.0, std_dev: 0.0}
      
      assert Baseline.z_score(100, stats) == 0.0
      assert Baseline.z_score(120, stats) == 3.0
      assert Baseline.z_score(80, stats) == -3.0
    end
  end

  describe "percentage_change/2" do
    test "calculates positive change" do
      assert Baseline.percentage_change(150, 100) == 50.0
    end

    test "calculates negative change" do
      assert Baseline.percentage_change(50, 100) == -50.0
    end

    test "handles zero baseline" do
      assert Baseline.percentage_change(100, 0) == 100.0
      assert Baseline.percentage_change(0, 0) == 0.0
    end
  end

  describe "iqr_anomaly?/2" do
    test "returns true for outliers" do
      values = [10, 20, 30, 40, 50, 60, 70, 80]
      
      assert Baseline.iqr_anomaly?(200, values) == true
      assert Baseline.iqr_anomaly?(-50, values) == true
    end

    test "returns false for values within IQR" do
      values = [10, 20, 30, 40, 50, 60, 70, 80]
      
      assert Baseline.iqr_anomaly?(45, values) == false
    end

    test "returns false with insufficient data" do
      assert Baseline.iqr_anomaly?(100, [10, 20, 30]) == false
    end
  end

  # Helper functions

  defp build_feature_store(attrs) do
    %FeatureStore{
      site: %Plausible.Site{domain: "example.com", timezone: "UTC"},
      date_range: Date.range(~D[2024-01-01], ~D[2024-01-07]),
      traffic_metrics: Map.get(attrs, :traffic_metrics, %{}),
      conversion_metrics: Map.get(attrs, :conversion_metrics, %{}),
      device_breakdown: Map.get(attrs, :device_breakdown, %{}),
      referrers: Map.get(attrs, :referrers, []),
      historical_baselines: Map.get(attrs, :historical_baselines, %{})
    }
  end
end
