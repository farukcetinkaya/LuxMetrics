defmodule Plausible.Insights.AttributionAnalyzerTest do
  use Plausible.DataCase, async: true
  alias Plausible.Insights.AttributionAnalyzer

  describe "analyze/2 input validation" do
    test "returns error for empty channel list" do
      assert {:error, reason} = AttributionAnalyzer.analyze([], %{})
      assert reason == "Must provide at least one channel"
    end

    test "accepts valid channels" do
      channels = [
        %{source: "google", medium: "cpc", campaign: "summer", visitors: 100, conversions: 10, revenue: 500.0, cost: 100.0}
      ]
      assert {:ok, result} = AttributionAnalyzer.analyze(channels, %{})
      assert length(result.channel_performance) == 1
    end
  end

  describe "analyze/2 roi calculation" do
    test "identifies high ROI channels" do
      channels = [
        %{source: "google", medium: "organic", campaign: nil, visitors: 1000, conversions: 50, revenue: 5000.0, cost: 0.0}, # inf ROI
        %{source: "fb", medium: "cpc", campaign: nil, visitors: 1000, conversions: 50, revenue: 200.0, cost: 100.0} # 100% ROI
      ]
      
      {:ok, result} = AttributionAnalyzer.analyze(channels)
      
      fb = Enum.find(result.channel_performance, &(&1.source == "fb"))
      assert fb.roi == 100.0
      assert fb.performance == :good
    end
  end
end
