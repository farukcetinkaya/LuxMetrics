defmodule PlausibleWeb.HealthController do
  @moduledoc """
  Health check endpoint for container orchestration and monitoring.
  """
  use PlausibleWeb, :controller

  require Logger

  @doc """
  Returns system health status.
  Used by Kubernetes, Docker health checks, and load balancers.
  """
  def index(conn, _params) do
    status = check_health()

    case status do
      :ok ->
        json(conn, %{
          status: "ok",
          version: Application.spec(:plausible, :vsn) |> to_string(),
          timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
        })

      {:error, reason} ->
        Logger.error("Health check failed: #{inspect(reason)}")

        conn
        |> put_status(:service_unavailable)
        |> json(%{
          status: "error",
          reason: to_string(reason),
          timestamp: DateTime.utc_now() |> DateTime.to_iso8601()
        })
    end
  end

  defp check_health do
    # Quick database connectivity check
    try do
      Plausible.Repo.query!("SELECT 1")
      :ok
    rescue
      e ->
        {:error, Exception.message(e)}
    end
  end
end
