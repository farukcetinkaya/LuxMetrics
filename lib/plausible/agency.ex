defmodule Plausible.Agency do
  @moduledoc """
  Main context for agency features.
  Provides unified API for permissions, branding, clients, and reporting.
  """

  alias Plausible.Agency.{Permissions, Branding, Client, ReportBuilder, Packaging}
  alias Plausible.Repo

  # ============= Permissions =============

  defdelegate has_permission?(role, permission), to: Permissions
  defdelegate can?(user, permission, resource \\ nil), to: Permissions
  defdelegate permissions_for(role), to: Permissions
  defdelegate roles(), to: Permissions

  @doc "Authorize action, raising if denied."
  def authorize!(user, permission, resource \\ nil) do
    if Permissions.can?(user, permission, resource) do
      :ok
    else
      raise Plausible.Agency.UnauthorizedError, permission: permission
    end
  end

  # ============= Branding =============

  @doc "Get branding for organization."
  def get_branding(organization_id) do
    Repo.get_by(Branding, organization_id: organization_id)
  end

  @doc "Update branding configuration."
  def update_branding(organization_id, attrs) do
    branding = get_branding(organization_id) || %Branding{organization_id: organization_id}
    
    branding
    |> Branding.changeset(attrs)
    |> Repo.insert_or_update()
  end

  # ============= Clients =============

  @doc "List clients for organization."
  def list_clients(organization_id) do
    Client
    |> where(organization_id: ^organization_id)
    |> order_by([c], desc: c.inserted_at)
    |> Repo.all()
  end

  @doc "Create a new client."
  def create_client(organization_id, attrs) do
    %Client{organization_id: organization_id}
    |> Client.changeset(attrs)
    |> Repo.insert()
  end

  @doc "Update client."
  def update_client(%Client{} = client, attrs) do
    client
    |> Client.changeset(attrs)
    |> Repo.update()
  end

  @doc "Delete client."
  def delete_client(%Client{} = client) do
    Repo.delete(client)
  end

  # ============= Reports =============

  @doc "Build report for site."
  def build_report(template, site, date_range, organization_id \\ nil) do
    branding = if organization_id, do: get_branding(organization_id), else: nil
    ReportBuilder.build(template, site, date_range, branding)
  end

  @doc "Export report to HTML."
  defdelegate report_to_html(report), to: ReportBuilder, as: :to_html

  @doc "Get available report sections."
  defdelegate available_report_sections(), to: ReportBuilder, as: :available_sections

  # ============= Packaging =============

  @doc "Check feature access."
  defdelegate has_feature?(tier, feature), to: Packaging

  @doc "Check usage limits."
  defdelegate within_limits?(tier, limit, value), to: Packaging

  @doc "Get upgrade requirements."
  defdelegate requires_upgrade?(tier, feature), to: Packaging

  @doc "Get all pricing tiers."
  defdelegate pricing_tiers(), to: Packaging, as: :all_tiers

  # ============= Helpers =============

  import Ecto.Query
end

defmodule Plausible.Agency.UnauthorizedError do
  @moduledoc "Raised when user lacks permission."
  
  defexception [:permission, :message]

  @impl true
  def exception(opts) do
    permission = Keyword.get(opts, :permission)
    msg = "Unauthorized: missing permission #{permission}"
    %__MODULE__{permission: permission, message: msg}
  end
end
