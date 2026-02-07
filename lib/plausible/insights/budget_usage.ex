defmodule Plausible.Insights.BudgetUsage do
  @moduledoc """
  Persistence schema for organization LLM budget usage.
  Tracks spending by month.
  """

  use Ecto.Schema
  import Ecto.Changeset

  schema "insights_budget_usage" do
    field :organization_id, :integer
    field :month, :date
    field :current_spend, :decimal
    
    timestamps(type: :utc_datetime)
  end

  def changeset(usage, attrs) do
    usage
    |> cast(attrs, [:organization_id, :month, :current_spend])
    |> validate_required([:organization_id, :month, :current_spend])
    |> unique_constraint([:organization_id, :month])
  end
end
