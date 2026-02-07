defmodule Plausible.Insights.LLM.Fuse do
  @moduledoc """
  Circuit breaker for LLM API calls.
   prevents cascading failures when external providers are down or slow.
  """
  
  # Uses :fuse library significantly, but implemented as a simple wrapper here 
  # to avoid external dependency if not present, or better yet, a simple state machine.
  
  use GenServer
  require Logger

  @name __MODULE__
  @reset_timeout_ms 60_000 # 1 minute
  @failure_threshold 5

  defstruct [:state, :failures, :last_failure_at]

  # Client API

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, :ok, name: @name)
  end

  @doc "Execute a function protected by the circuit breaker."
  def run(func) do
    if allow_request?() do
      try do
        result = func.()
        case result do
          {:ok, _} -> 
            record_success()
            result
          {:error, _} -> 
            record_failure()
            result
          _ -> 
            record_success()
            result
        end
      rescue
        e ->
          record_failure()
          {:error, e}
      end
    else
      {:error, :circuit_open}
    end
  end

  def allow_request? do
    GenServer.call(@name, :check)
  end

  def record_success do
    GenServer.cast(@name, :success)
  end

  def record_failure do
    GenServer.cast(@name, :failure)
  end

  # Server Callbacks

  @impl true
  def init(:ok) do
    {:ok, %__MODULE__{state: :closed, failures: 0, last_failure_at: nil}}
  end

  @impl true
  def handle_call(:check, _from, state) do
    allow = case state.state do
      :closed -> true
      :open -> 
        # Check if reset timeout has passed
        time_diff = System.system_time(:millisecond) - state.last_failure_at
        if time_diff > @reset_timeout_ms do
          true # Half-open conceptually, allowing one request to try
        else
          false
        end
    end
    
    # If we are allowing a request in open state, we essentially switch to half-open
    # but for simplicity we'll just return true and let the result dictate next state
    {:reply, allow, state}
  end

  @impl true
  def handle_cast(:success, state) do
    # On success, always reset to closed
    {:noreply, %{state | state: :closed, failures: 0}}
  end

  @impl true
  def handle_cast(:failure, state) do
    new_failures = state.failures + 1
    new_state = if new_failures >= @failure_threshold do
      Logger.warning("LLM Circuit Breaker OPENED due to #{new_failures} failures")
      :open
    else
      state.state
    end
    
    {:noreply, %{state | state: new_state, failures: new_failures, last_failure_at: System.system_time(:millisecond)}}
  end
end
