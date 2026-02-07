defmodule Plausible.Insights.Metrics do
  @moduledoc """
  Telemetry and performance metrics for AI Insights.
  
  Tracks:
  - Generation latency
  - Cache hit/miss rates
  - LLM API usage and costs
  - Error rates
  """

  use GenServer
  require Logger

  @table_name :insights_metrics

  # Client API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Record insight generation timing.
  """
  @spec record_generation(String.t(), integer(), boolean(), boolean()) :: :ok
  def record_generation(domain, duration_ms, from_cache, used_llm) do
    :ets.update_counter(@table_name, :total_generations, 1, {:total_generations, 0})
    :ets.update_counter(@table_name, :total_duration_ms, duration_ms, {:total_duration_ms, 0})
    
    if from_cache do
      :ets.update_counter(@table_name, :cache_hits, 1, {:cache_hits, 0})
    else
      :ets.update_counter(@table_name, :cache_misses, 1, {:cache_misses, 0})
    end
    
    if used_llm do
      :ets.update_counter(@table_name, :llm_calls, 1, {:llm_calls, 0})
    end
    
    # Track per-domain stats
    domain_key = {:domain, domain}
    :ets.update_counter(@table_name, domain_key, 1, {domain_key, 0})
    
    :ok
  end

  @doc """
  Record LLM API cost.
  """
  @spec record_llm_cost(String.t(), integer(), integer()) :: :ok
  def record_llm_cost(_provider, input_tokens, output_tokens) do
    :ets.update_counter(@table_name, :total_input_tokens, input_tokens, {:total_input_tokens, 0})
    :ets.update_counter(@table_name, :total_output_tokens, output_tokens, {:total_output_tokens, 0})
    :ok
  end

  @doc """
  Record an error.
  """
  @spec record_error(atom()) :: :ok
  def record_error(error_type) do
    :ets.update_counter(@table_name, {:error, error_type}, 1, {{:error, error_type}, 0})
    :ets.update_counter(@table_name, :total_errors, 1, {:total_errors, 0})
    :ok
  end

  @doc """
  Get all metrics.
  """
  @spec get_all() :: map()
  def get_all do
    total_gen = get_counter(:total_generations)
    cache_hits = get_counter(:cache_hits)
    cache_misses = get_counter(:cache_misses)
    
    cache_hit_rate = if total_gen > 0 do
      Float.round(cache_hits / (cache_hits + cache_misses) * 100, 2)
    else
      0.0
    end
    
    avg_duration = if total_gen > 0 do
      Float.round(get_counter(:total_duration_ms) / total_gen, 2)
    else
      0.0
    end
    
    %{
      generations: %{
        total: total_gen,
        cache_hits: cache_hits,
        cache_misses: cache_misses,
        cache_hit_rate: cache_hit_rate,
        avg_duration_ms: avg_duration
      },
      llm: %{
        total_calls: get_counter(:llm_calls),
        input_tokens: get_counter(:total_input_tokens),
        output_tokens: get_counter(:total_output_tokens),
        estimated_cost_usd: calculate_estimated_cost()
      },
      errors: %{
        total: get_counter(:total_errors),
        by_type: get_error_breakdown()
      }
    }
  end

  @doc """
  Reset all metrics.
  """
  @spec reset() :: :ok
  def reset do
    :ets.delete_all_objects(@table_name)
    :ok
  end

  # Server Callbacks

  @impl true
  def init(_opts) do
    table = :ets.new(@table_name, [
      :named_table,
      :set,
      :public,
      read_concurrency: true,
      write_concurrency: true
    ])
    
    {:ok, %{table: table}}
  end

  # Private Functions

  defp get_counter(key) do
    case :ets.lookup(@table_name, key) do
      [{^key, value}] -> value
      [] -> 0
    end
  end

  defp get_error_breakdown do
    :ets.foldl(fn 
      {{:error, type}, count}, acc -> Map.put(acc, type, count)
      _, acc -> acc
    end, %{}, @table_name)
  end

  defp calculate_estimated_cost do
    # OpenAI pricing: $0.15/1M input, $0.60/1M output for GPT-4o-mini
    input_tokens = get_counter(:total_input_tokens)
    output_tokens = get_counter(:total_output_tokens)
    
    input_cost = input_tokens / 1_000_000 * 0.15
    output_cost = output_tokens / 1_000_000 * 0.60
    
    Float.round(input_cost + output_cost, 4)
  end
end
