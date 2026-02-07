defmodule Plausible.Repo.Migrations.CreateInsightAuditLogs do
  use Ecto.Migration

  def change do
    create table(:insight_audit_logs) do
      add :organization_id, :integer, null: false
      add :user_id, :integer
      add :site_id, :integer
      add :action, :string, null: false
      add :provider, :string
      add :model, :string
      add :input_tokens, :integer
      add :output_tokens, :integer
      add :cost_usd, :decimal, precision: 10, scale: 6
      add :prompt_hash, :string
      add :response_status, :string
      add :error_message, :text
      add :duration_ms, :integer
      add :metadata, :map

      timestamps(type: :utc_datetime)
    end

    create index(:insight_audit_logs, [:organization_id])
    create index(:insight_audit_logs, [:organization_id, :inserted_at])
    create index(:insight_audit_logs, [:action])
  end
end
