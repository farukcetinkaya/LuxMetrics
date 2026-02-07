defmodule Plausible.Insights.AnomalyDetectorTest do
  use Plausible.DataCase, async: true

  alias Plausible.Insights.{AnomalyDetector, FeatureStore, Baseline}

  describe "detect/1" do
    test "returns empty list when no anomalies detected" do
      store = build_feature_store(%{
        traffic_metrics: %{visitors: 100, pageviews: 200},
        historical_baselines: %{
          week: %{visitors: 100, pageviews: 200},
          month: %{visitors: 100, pageviews: 200},
          quarter: %{visitors: 100, pageviews: 200}
        }
      })

      assert {:ok, []} = AnomalyDetector.detect(store)
    end

    test "detects significant traffic increase" do
      store = build_feature_store(%{
        traffic_metrics: %{visitors: 200, pageviews: 400},
        historical_baselines: %{
          week: %{visitors: 100, pageviews: 200},
          month: %{visitors: 100, pageviews: 200},
          quarter: %{visitors: 100, pageviews: 200}
        }
      })

      assert {:ok, anomalies} = AnomalyDetector.detect(store)
      assert length(anomalies) > 0
      
      visitor_anomaly = Enum.find(anomalies, &(&1.metric == :visitors))
      assert visitor_anomaly.direction == :up
      assert visitor_anomaly.deviation > 0
    end

    test "detects significant traffic decrease" do
      store = build_feature_store(%{
        traffic_metrics: %{visitors: 50, pageviews: 100},
        historical_baselines: %{
          week: %{visitors: 100, pageviews: 200},
          month: %{visitors: 100, pageviews: 200},
          quarter: %{visitors: 100, pageviews: 200}
        }
      })

      assert {:ok, anomalies} = AnomalyDetector.detect(store)
      
      visitor_anomaly = Enum.find(anomalies, &(&1.metric == :visitors))
      assert visitor_anomaly.direction == :down
    end

    test "sorts anomalies by severity" do
      store = build_feature_store(%{
        traffic_metrics: %{visitors: 500, pageviews: 150, bounce_rate: 10},
        historical_baselines: %{
          week: %{visitors: 100, pageviews: 100, bounce_rate: 50},
          month: %{visitors: 100, pageviews: 100, bounce_rate: 50},
          quarter: %{visitors: 100, pageviews: 100, bounce_rate: 50}
        }
      })

      assert {:ok, anomalies} = AnomalyDetector.detect(store)
      
      severities = Enum.map(anomalies, & &1.severity)
      assert severities == Enum.sort(severities, fn a, b -> 
        severity_rank(a) >= severity_rank(b)
      end)
    end
  end

  describe "threshold_for/1" do
    test "returns correct thresholds for each severity" do
      assert AnomalyDetector.threshold_for(:low) == 1.5
      assert AnomalyDetector.threshold_for(:medium) == 2.0
      assert AnomalyDetector.threshold_for(:high) == 2.5
      assert AnomalyDetector.threshold_for(:critical) == 3.0
    end
  end

  describe "detectable?/1" do
    test "returns true for supported metrics" do
      assert AnomalyDetector.detectable?(:visitors)
      assert AnomalyDetector.detectable?(:bounce_rate)
      assert AnomalyDetector.detectable?(:conversion_rate)
    end

    test "returns false for unsupported metrics" do
      refute AnomalyDetector.detectable?(:unknown_metric)
    end
  end

  # Helper functions

  defp build_feature_store(attrs) do
    site = %Plausible.Site{domain: "example.com", timezone: "UTC"}
    date_range = Date.range(~D[2024-01-01], ~D[2024-01-07])

    %FeatureStore{
      site: site,
      date_range: date_range,
      traffic_metrics: Map.get(attrs, :traffic_metrics, %{}),
      conversion_metrics: Map.get(attrs, :conversion_metrics, %{}),
      device_breakdown: Map.get(attrs, :device_breakdown, %{}),
      referrers: Map.get(attrs, :referrers, []),
      historical_baselines: Map.get(attrs, :historical_baselines, %{})
    }
  end

  defp severity_rank(:critical), do: 4
  defp severity_rank(:high), do: 3
  defp severity_rank(:medium), do: 2
  defp severity_rank(:low), do: 1
end
