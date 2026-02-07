defmodule PlausibleWeb.Api.AgencyController do
  @moduledoc "API controller for agency features."

  use PlausibleWeb, :controller
  alias Plausible.Agency

  plug :authorize_agency

  # ============= Branding =============

  def get_branding(conn, _params) do
    org_id = conn.assigns[:organization_id]
    branding = Agency.get_branding(org_id)
    json(conn, %{branding: branding || %{}})
  end

  def update_branding(conn, %{"branding" => attrs}) do
    org_id = conn.assigns[:organization_id]
    
    case Agency.update_branding(org_id, attrs) do
      {:ok, branding} -> json(conn, %{status: "ok", branding: branding})
      {:error, changeset} -> 
        conn |> put_status(400) |> json(%{error: format_errors(changeset)})
    end
  end

  # ============= Clients =============

  def list_clients(conn, _params) do
    org_id = conn.assigns[:organization_id]
    clients = Agency.list_clients(org_id)
    json(conn, %{clients: clients})
  end

  def create_client(conn, %{"client" => attrs}) do
    org_id = conn.assigns[:organization_id]
    
    case Agency.create_client(org_id, attrs) do
      {:ok, client} -> conn |> put_status(201) |> json(%{client: client})
      {:error, changeset} -> 
        conn |> put_status(400) |> json(%{error: format_errors(changeset)})
    end
  end

  def update_client(conn, %{"id" => id, "client" => attrs}) do
    with {:ok, client} <- get_client(conn, id),
         {:ok, updated} <- Agency.update_client(client, attrs) do
      json(conn, %{client: updated})
    else
      {:error, :not_found} -> conn |> put_status(404) |> json(%{error: "Client not found"})
      {:error, changeset} -> conn |> put_status(400) |> json(%{error: format_errors(changeset)})
    end
  end

  def delete_client(conn, %{"id" => id}) do
    with {:ok, client} <- get_client(conn, id),
         {:ok, _} <- Agency.delete_client(client) do
      json(conn, %{status: "deleted"})
    else
      _ -> conn |> put_status(404) |> json(%{error: "Client not found"})
    end
  end

  # ============= Reports =============

  def build_report(conn, %{"site_id" => site_id, "template" => template_params}) do
    org_id = conn.assigns[:organization_id]
    
    with {:ok, site} <- get_site(site_id),
         {:ok, date_range} <- parse_date_range(template_params),
         template <- build_template(template_params),
         {:ok, report} <- Agency.build_report(template, site, date_range, org_id) do
      json(conn, %{report: report})
    else
      {:error, reason} -> conn |> put_status(400) |> json(%{error: reason})
    end
  end

  def export_report_html(conn, %{"report" => report}) do
    html = Agency.report_to_html(report)
    conn |> put_resp_content_type("text/html") |> send_resp(200, html)
  end

  # ============= Team =============

  def list_team(conn, _params) do
    # TODO: Implement team listing
    json(conn, %{team: []})
  end

  def invite_member(conn, %{"email" => email, "role" => role}) do
    # TODO: Implement invitation
    json(conn, %{status: "invited", email: email, role: role})
  end

  # ============= Pricing Tiers =============

  def pricing_tiers(conn, _params) do
    tiers = Agency.pricing_tiers()
    json(conn, %{tiers: tiers})
  end

  # ============= Private =============

  defp authorize_agency(conn, _opts) do
    # Check agency tier access
    org_id = get_organization_id(conn)
    
    if org_id do
      assign(conn, :organization_id, org_id)
    else
      conn |> put_status(403) |> json(%{error: "Agency features require upgrade"}) |> halt()
    end
  end

  defp get_organization_id(conn) do
    case conn.assigns[:current_user] do
      %{organization_id: id} -> id
      _ -> nil
    end
  end

  defp get_client(conn, id) do
    case Plausible.Repo.get(Plausible.Agency.Client, id) do
      nil -> {:error, :not_found}
      client -> {:ok, client}
    end
  end

  defp get_site(site_id) do
    case Plausible.Repo.get(Plausible.Site, site_id) do
      nil -> {:error, "Site not found"}
      site -> {:ok, site}
    end
  end

  defp parse_date_range(%{"from" => from, "to" => to}) do
    with {:ok, f} <- Date.from_iso8601(from),
         {:ok, t} <- Date.from_iso8601(to) do
      {:ok, Date.range(f, t)}
    else
      _ -> {:error, "Invalid date range"}
    end
  end
  defp parse_date_range(_) do
    today = Date.utc_today()
    {:ok, Date.range(Date.add(today, -29), today)}
  end

  defp build_template(params) do
    %{
      name: params["name"] || "Report",
      sections: params["sections"] || [%{type: :overview, title: "Overview"}],
      include_insights: params["include_insights"] != false,
      recipients: params["recipients"] || [],
      schedule: params["schedule"]
    }
  end

  defp format_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, _} -> msg end)
  end
end
