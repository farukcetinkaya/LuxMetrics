defmodule Plausible.Insights.Supervisor do
  @moduledoc """
  Supervisor for AI Insights services.
  
  Manages the lifecycle of:
  - Insights Cache (ETS-based caching)
  - Rate Limiter (Token bucket rate limiting)
  - Metrics (Performance telemetry)
  """

  use Supervisor

  def start_link(init_arg) do
    Supervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @impl true
  def init(_init_arg) do
    children = [
      Plausible.Insights.Cache,
      Plausible.Insights.RateLimiter,
      Plausible.Insights.Metrics,
      Plausible.Insights.BudgetManager,
      Plausible.Insights.LLM.Fuse
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
