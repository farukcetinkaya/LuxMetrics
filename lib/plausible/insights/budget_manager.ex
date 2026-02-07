defmodule Plausible.Insights.BudgetManager do
  @moduledoc """
  Per-tenant LLM budget management to prevent cost overruns.
  Tracks spending per organization and enforces monthly limits based on tier.
  """

  use GenServer
  require Logger

  alias Plausible.Repo
  alias Plausible.Insights.BudgetUsage
  import Ecto.Query

  @table_name :insights_budget_tracker
  
  # Default limits per tier (monthly USD) - aligned with plans_v5.json
  @tier_limits %{
    starter: 0.0,      # No LLM access
    growth: 5.0,       # Basic AI access
    business: 25.0,    # Full AI access
    enterprise: 500.0  # Unlimited practically
  }

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def init(_) do
    :ets.new(@table_name, [:set, :named_table, :public, read_concurrency: true])
    load_budgets_from_db()
    {:ok, %{}}
  end

  @doc "Check if organization has budget for LLM call."
  @spec check_budget(integer() | nil, atom()) :: :ok | {:error, :budget_exceeded} | {:error, :tier_not_allowed}
  def check_budget(nil, _tier), do: {:error, :tier_not_allowed}
  def check_budget(organization_id, tier \\ :business) do
    limit = get_limit(tier)
    
    if limit == 0.0 do
      {:error, :tier_not_allowed}
    else
      usage = get_org_usage(organization_id)
      
      if usage.current_spend < limit do
        :ok
      else
        Logger.warning("[Budget] Org #{organization_id} exceeded budget: $#{usage.current_spend}/$#{limit}")
        {:error, :budget_exceeded}
      end
    end
  end

  @doc "Track cost for an organization."
  @spec track_cost(integer() | nil, String.t(), number(), number()) :: float()
  def track_cost(nil, _provider, _input, _output), do: 0.0
  def track_cost(organization_id, provider, input_tokens, output_tokens) do
    cost = calculate_cost(provider, input_tokens, output_tokens)
    GenServer.cast(__MODULE__, {:add_cost, organization_id, cost})
    cost
  end

  @doc "Get current spend for organization."
  @spec get_spend(integer()) :: float()
  def get_spend(organization_id) do
    get_org_usage(organization_id).current_spend
  end

  @doc "Get usage for all organizations (admin view)."
  def get_all_usage do
    :ets.tab2list(@table_name)
    |> Enum.map(fn {{:usage, org_id, _month}, usage} -> {org_id, usage} end)
    |> Map.new()
  end

  # Server Callbacks

  def handle_cast({:add_cost, org_id, cost}, state) do
    key = {:usage, org_id, current_month()}
    usage = get_org_usage(org_id)
    
    new_spend = usage.current_spend + cost
    new_usage = %{usage | current_spend: new_spend}
    :ets.insert(@table_name, {key, new_usage})
    
    # Async persist to DB
    Task.start(fn -> persist_usage(org_id, new_spend) end)
    
    {:noreply, state}
  end

  def handle_info({:reset, org_id}, state) do
    key = {:usage, org_id, current_month()}
    :ets.insert(@table_name, {key, %{current_spend: 0.0, month: current_month()}})
    {:noreply, state}
  end

  # Private Helpers

  defp get_org_usage(org_id) do
    key = {:usage, org_id, current_month()}
    
    case :ets.lookup(@table_name, key) do
      [{^key, usage}] -> 
        if usage.month == current_month(), do: usage, else: default_usage()
      [] -> 
        default_usage()
    end
  end

  defp default_usage, do: %{current_spend: 0.0, month: current_month()}

  defp get_limit(tier) when is_atom(tier) do
    Map.get(@tier_limits, tier, 0.0)
  end

  defp current_month do
    {y, m, _} = Date.to_erl(Date.utc_today())
    {y, m}
  end

  defp load_budgets_from_db do
    {y, m} = current_month()
    date = Date.new!(y, m, 1)
    
    try do
      BudgetUsage
      |> where([b], b.month == ^date)
      |> Repo.all()
      |> Enum.each(fn budget ->
        key = {:usage, budget.organization_id, {y, m}}
        val = %{current_spend: Decimal.to_float(budget.current_spend), month: {y, m}}
        :ets.insert(@table_name, {key, val})
      end)
    rescue
      _ -> :ok  # Table may not exist yet
    end
  end

  defp persist_usage(org_id, spend) do
    {y, m} = current_month()
    date = Date.new!(y, m, 1)
    
    case Repo.get_by(BudgetUsage, organization_id: org_id, month: date) do
      nil ->
        %BudgetUsage{}
        |> BudgetUsage.changeset(%{
          organization_id: org_id,
          month: date,
          current_spend: Decimal.from_float(spend)
        })
        |> Repo.insert()
        
      existing ->
        existing
        |> BudgetUsage.changeset(%{current_spend: Decimal.from_float(spend)})
        |> Repo.update()
    end
  rescue
    e -> Logger.error("Failed to persist budget usage: #{inspect(e)}")
  end

  # Pricing per 1K tokens
  defp calculate_cost("openai", input, output) do
    (input * 0.00015 + output * 0.0006) / 1000.0
  end
  defp calculate_cost("anthropic", input, output) do
    (input * 0.00025 + output * 0.00125) / 1000.0
  end
  defp calculate_cost(_, _, _), do: 0.0
end
