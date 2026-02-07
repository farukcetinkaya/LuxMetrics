defmodule Plausible.Insights.AuditLog do
  @moduledoc """
  Audit logging for AI Insights operations.
  Tracks who triggered LLM calls, what data was sent, and costs incurred.
  """

  use Ecto.Schema
  import Ecto.Changeset
  alias Plausible.Repo

  @type t :: %__MODULE__{}

  schema "insight_audit_logs" do
    field :organization_id, :integer
    field :user_id, :integer
    field :site_id, :integer
    field :action, :string          # "llm_call", "insight_view", "report_export"
    field :provider, :string        # "openai", "anthropic"
    field :model, :string
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :cost_usd, :decimal
    field :prompt_hash, :string     # SHA256 of prompt (not the prompt itself)
    field :response_status, :string # "success", "error", "timeout"
    field :error_message, :string
    field :duration_ms, :integer
    field :metadata, :map

    timestamps(type: :utc_datetime)
  end

  @required_fields [:organization_id, :action]
  @optional_fields [:user_id, :site_id, :provider, :model, :input_tokens, :output_tokens,
                    :cost_usd, :prompt_hash, :response_status, :error_message, :duration_ms, :metadata]

  def changeset(log, attrs) do
    log
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_inclusion(:action, ["llm_call", "insight_view", "report_export", "funnel_analysis", "attribution"])
    |> validate_inclusion(:response_status, ["success", "error", "timeout", "budget_exceeded", nil])
  end

  @doc "Log an LLM call."
  def log_llm_call(attrs) do
    prompt_hash = if attrs[:prompt], do: hash_prompt(attrs[:prompt]), else: nil
    
    %__MODULE__{}
    |> changeset(Map.merge(attrs, %{
      action: "llm_call",
      prompt_hash: prompt_hash
    }))
    |> Repo.insert()
  end

  @doc "Log an insight view (for tracking usage without LLM)."
  def log_insight_view(organization_id, user_id, site_id) do
    %__MODULE__{}
    |> changeset(%{
      organization_id: organization_id,
      user_id: user_id,
      site_id: site_id,
      action: "insight_view",
      response_status: "success"
    })
    |> Repo.insert()
  end

  @doc "Get usage summary for an organization."
  def usage_summary(organization_id, start_date \\ nil) do
    import Ecto.Query
    
    start_date = start_date || Date.add(Date.utc_today(), -30)
    
    __MODULE__
    |> where([l], l.organization_id == ^organization_id)
    |> where([l], l.inserted_at >= ^start_date)
    |> group_by([l], l.action)
    |> select([l], %{
      action: l.action,
      count: count(l.id),
      total_tokens: sum(coalesce(l.input_tokens, 0) + coalesce(l.output_tokens, 0)),
      total_cost: sum(l.cost_usd)
    })
    |> Repo.all()
  end

  @doc "Get recent logs for debugging."
  def recent_logs(organization_id, limit \\ 50) do
    import Ecto.Query
    
    __MODULE__
    |> where([l], l.organization_id == ^organization_id)
    |> order_by([l], desc: l.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  defp hash_prompt(prompt) when is_binary(prompt) do
    :crypto.hash(:sha256, prompt) |> Base.encode16(case: :lower)
  end
  defp hash_prompt(_), do: nil
end
