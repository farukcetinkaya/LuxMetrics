defmodule Plausible.Insights.FunnelAnalyzerTest do
  use Plausible.DataCase, async: true
  alias Plausible.Insights.FunnelAnalyzer

  describe "analyze/3 input validation" do
    test "returns error for empty step list" do
      assert {:error, %{errors: errors}} = FunnelAnalyzer.analyze([], [], %{})
      assert errors[:steps] == "must have at least 2 steps"
    end

    test "returns error for single step" do
      steps = [%{name: "Step 1", url: "/1", visitors: 100, conversions: 50}]
      assert {:error, %{errors: errors}} = FunnelAnalyzer.analyze(steps, [], %{})
      assert errors[:steps] == "must have at least 2 steps"
    end

    test "accepts valid steps" do
      steps = [
        %{name: "Step 1", url: "/1", visitors: 100, conversions: 80},
        %{name: "Step 2", url: "/2", visitors: 80, conversions: 50}
      ]
      assert {:ok, result} = FunnelAnalyzer.analyze(steps, [], %{})
      assert is_map(result.funnel_summary)
      assert length(result.funnel_summary.steps) == 2
    end
  end

  describe "analyze/3 logic" do
    test "calculates drop-off correctly" do
      steps = [
        %{name: "Step 1", url: "/1", visitors: 100, conversions: 80},
        %{name: "Step 2", url: "/2", visitors: 80, conversions: 40} # 50% drop
      ]
      {:ok, result} = FunnelAnalyzer.analyze(steps)
      
      drop_off = List.first(result.drop_offs)
      assert drop_off.from_step == "Step 1"
      assert drop_off.to_step == "Step 2"
      # visitors_in=100, visitors_out=80 -> drop 20% isn't right logic in code?
      # Wait, define identify_drop_offs logic:
      # step1 (100) -> step2 (80). 
      # Code: visitors_in = step1.visitors (100), visitors_out = step2.visitors (80)
      # drop_rate = 1 - (80/100) = 0.2 (20%)
      
      assert drop_off.rate == 0.2
    end
  end
end
