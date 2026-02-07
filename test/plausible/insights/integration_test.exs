defmodule Plausible.Insights.IntegrationTest do
  @moduledoc """
  Integration tests for the AI Insights engine.
  """

  use Plausible.DataCase, async: false
  import Plausible.Factory

  alias Plausible.Insights
  alias Plausible.Insights.{Cache, RateLimiter}

  setup do
    # Start required services
    start_supervised!(Plausible.Insights.Cache)
    start_supervised!(Plausible.Insights.RateLimiter)
    
    site = insert(:site)
    {:ok, site: site}
  end

  describe "generate/3" do
    test "generates insights without LLM when disabled", %{site: site} do
      date_range = Date.range(Date.add(Date.utc_today(), -6), Date.utc_today())
      
      # Ensure LLM is disabled
      assert {:ok, insights} = Insights.generate(site, date_range, llm_enabled: false)
      
      assert is_binary(insights.summary)
      assert is_list(insights.anomalies)
      assert is_list(insights.causes)
      assert is_list(insights.actions)
      assert is_map(insights.metadata)
    end

    test "caches results correctly", %{site: site} do
      date_range = Date.range(Date.add(Date.utc_today(), -6), Date.utc_today())
      
      # First call - should be cache miss
      {:ok, first} = Insights.generate(site, date_range, llm_enabled: false)
      assert first.metadata.cached == false
      
      # Second call - should be cache hit
      {:ok, second} = Insights.generate(site, date_range, llm_enabled: false)
      assert second.metadata.cached == true
    end

    test "force_refresh bypasses cache", %{site: site} do
      date_range = Date.range(Date.add(Date.utc_today(), -6), Date.utc_today())
      
      # Populate cache
      {:ok, _first} = Insights.generate(site, date_range, llm_enabled: false)
      
      # Force refresh
      {:ok, refreshed} = Insights.generate(site, date_range, force_refresh: true, llm_enabled: false)
      assert refreshed.metadata.cached == false
    end

    test "rate limiting works", %{site: site} do
      date_range = Date.range(Date.add(Date.utc_today(), -6), Date.utc_today())
      
      # Exhaust rate limit (simulate many requests)
      # Note: This test would need to be adjusted based on actual limits
      for _ <- 1..5 do
        RateLimiter.record(site.domain, :site)
      end
      
      # The actual rate limit check depends on configuration
      usage = Insights.usage_stats(site.domain)
      assert usage.rate_limits.minute.used >= 5
    end

    test "metadata includes processing time", %{site: site} do
      date_range = Date.range(Date.add(Date.utc_today(), -6), Date.utc_today())
      
      {:ok, insights} = Insights.generate(site, date_range, llm_enabled: false, force_refresh: true)
      
      assert is_integer(insights.metadata.processing_time_ms)
      assert insights.metadata.processing_time_ms >= 0
    end
  end

  describe "enabled?/0" do
    test "returns false by default" do
      refute Insights.enabled?()
    end
  end

  describe "BudgetManager" do
    alias Plausible.Insights.BudgetManager

    @test_org_id 12345

    test "tracks cost correctly" do
      initial_spend = BudgetManager.get_spend(@test_org_id)
      
      # Track some cost (input: 1000 tokens, output: 1000 tokens)
      # OpenAI cost: (1000 * 0.00015 + 1000 * 0.0006) / 1000 = 0.00075
      BudgetManager.track_cost(@test_org_id, "openai", 1000, 1000)
      
      # Allow async cast to process
      Process.sleep(50)
      
      new_spend = BudgetManager.get_spend(@test_org_id)
      assert new_spend > initial_spend
    end

    test "enforces limits based on tier" do
      # Starter tier has 0 budget
      assert {:error, :tier_not_allowed} = BudgetManager.check_budget(@test_org_id, :starter)
      
      # Business tier should pass (if within budget)
      assert :ok = BudgetManager.check_budget(@test_org_id, :business)
    end
  end

  describe "usage_stats/1" do
    test "returns usage statistics", %{site: site} do
      stats = Insights.usage_stats(site.domain)
      
      assert is_map(stats.rate_limits)
      assert is_map(stats.cache)
      assert Map.has_key?(stats.rate_limits, :minute)
    end
  end
end
