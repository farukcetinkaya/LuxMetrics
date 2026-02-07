defmodule Plausible.Agency.Client do
  @moduledoc """
  Client management for agencies.
  Tracks client accounts, sites, and access.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "agency_clients" do
    belongs_to :organization, Plausible.Auth.Organization

    field :name, :string
    field :email, :string
    field :company, :string
    field :status, :string, default: "active"  # active, paused, churned
    field :notes, :string
    field :monthly_fee, :decimal
    field :contract_start, :date
    field :contract_end, :date

    has_many :site_assignments, Plausible.Agency.ClientSite
    
    timestamps()
  end

  @required_fields [:name, :email]
  @optional_fields [:company, :status, :notes, :monthly_fee, :contract_start, :contract_end]

  def changeset(client, attrs) do
    client
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_format(:email, ~r/@/)
    |> validate_inclusion(:status, ["active", "paused", "churned"])
  end

  @doc "Check if client is active."
  def active?(%__MODULE__{status: "active"}), do: true
  def active?(_), do: false

  @doc "Calculate monthly revenue from client."
  def monthly_revenue(%__MODULE__{monthly_fee: nil}), do: Decimal.new(0)
  def monthly_revenue(%__MODULE__{monthly_fee: fee}), do: fee
end

defmodule Plausible.Agency.ClientSite do
  @moduledoc "Links clients to their sites."

  use Ecto.Schema
  import Ecto.Changeset

  schema "agency_client_sites" do
    belongs_to :client, Plausible.Agency.Client
    belongs_to :site, Plausible.Site

    field :access_level, :string, default: "view"  # view, manage
    field :added_at, :utc_datetime

    timestamps()
  end

  def changeset(cs, attrs) do
    cs
    |> cast(attrs, [:client_id, :site_id, :access_level])
    |> validate_required([:client_id, :site_id])
    |> validate_inclusion(:access_level, ["view", "manage"])
    |> unique_constraint([:client_id, :site_id])
  end
end
