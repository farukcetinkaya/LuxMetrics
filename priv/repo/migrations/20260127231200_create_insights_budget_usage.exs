defmodule Plausible.Repo.Migrations.CreateInsightsBudgetUsage do
  use Ecto.Migration

  def change do
    create table(:insights_budget_usage) do
      add :organization_id, :integer, null: false
      add :month, :date, null: false
      add :current_spend, :decimal, precision: 10, scale: 6, default: 0.0

      timestamps(type: :utc_datetime)
    end

    create unique_index(:insights_budget_usage, [:organization_id, :month])
  end
end
