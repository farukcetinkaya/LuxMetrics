defmodule Plausible.Insights.Notifier do
  @moduledoc """
  Email notification system for AI insights and anomaly alerts.
  
  Supports:
  - Real-time critical anomaly alerts
  - Daily/weekly insight digests
  - Customizable notification preferences
  """

  use Oban.Worker, queue: :insights_notifications, max_attempts: 3

  alias Plausible.{Repo, Sites, Mailer}
  alias Plausible.Insights
  alias Plausible.Insights.NotifierEmail
  require Logger

  @digest_types [:daily, :weekly]

  @doc """
  Send an immediate alert for critical anomalies.
  """
  @spec send_alert(Plausible.Site.t(), list(map())) :: {:ok, term()} | {:error, term()}
  def send_alert(site, anomalies) do
    critical_anomalies = Enum.filter(anomalies, &(&1.severity in [:critical, :high]))
    
    if Enum.empty?(critical_anomalies) do
      {:ok, :no_critical_anomalies}
    else
      site
      |> get_alert_recipients()
      |> Enum.each(fn user ->
        NotifierEmail.alert_email(user, site, critical_anomalies)
        |> Mailer.deliver_later()
      end)
      
      {:ok, :alerts_queued}
    end
  end

  @doc """
  Schedule a digest email for a site.
  """
  @spec schedule_digest(Plausible.Site.t(), atom()) :: {:ok, Oban.Job.t()} | {:error, term()}
  def schedule_digest(site, digest_type) when digest_type in @digest_types do
    %{
      "site_id" => site.id,
      "digest_type" => Atom.to_string(digest_type)
    }
    |> __MODULE__.new(scheduled_at: next_digest_time(digest_type))
    |> Oban.insert()
  end

  @doc """
  Check if notifications are enabled for a site.
  """
  @spec enabled?(Plausible.Site.t()) :: boolean()
  def enabled?(site) do
    get_preferences(site).enabled
  end

  @doc """
  Update notification preferences for a site.
  """
  @spec update_preferences(Plausible.Site.t(), map()) :: {:ok, map()} | {:error, term()}
  def update_preferences(site, preferences) do
    # In production, this would update database settings
    # For now, returns merged preferences
    current = get_preferences(site)
    updated = Map.merge(current, preferences)
    {:ok, updated}
  end

  # Oban Worker Implementation

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"site_id" => site_id, "digest_type" => digest_type}}) do
    site = Sites.get_by_id(site_id)
    
    if site && enabled?(site) do
      digest_type_atom = String.to_existing_atom(digest_type)
      date_range = date_range_for_digest(digest_type_atom)
      
      case Insights.generate(site, date_range, llm_enabled: true) do
        {:ok, insights} ->
          send_digest(site, insights, digest_type_atom)
          reschedule_digest(site, digest_type_atom)
          :ok
          
        {:error, reason} ->
          Logger.warning("Failed to generate insights for digest: #{inspect(reason)}")
          {:error, reason}
      end
    else
      :ok
    end
  end

  # Private Functions

  defp send_digest(site, insights, digest_type) do
    recipients = get_digest_recipients(site, digest_type)
    
    Enum.each(recipients, fn user ->
      NotifierEmail.digest_email(user, site, insights, digest_type)
      |> Mailer.deliver_later()
    end)
  end

  defp reschedule_digest(site, digest_type) do
    schedule_digest(site, digest_type)
  end

  defp get_alert_recipients(site) do
    site
    |> Sites.owner_and_admins()
    |> Enum.filter(&notification_enabled?(&1, :alerts))
  end

  defp get_digest_recipients(site, digest_type) do
    site
    |> Sites.owner_and_admins()
    |> Enum.filter(&notification_enabled?(&1, digest_type))
  end

  defp notification_enabled?(_user, _type) do
    # In production, check user preferences in database
    true
  end

  defp get_preferences(_site) do
    # In production, fetch from database
    %{
      enabled: true,
      alerts: true,
      daily_digest: false,
      weekly_digest: true,
      alert_threshold: :high
    }
  end

  defp next_digest_time(:daily) do
    now = DateTime.utc_now()
    tomorrow = Date.add(DateTime.to_date(now), 1)
    DateTime.new!(tomorrow, ~T[08:00:00], "Etc/UTC")
  end

  defp next_digest_time(:weekly) do
    now = DateTime.utc_now()
    today = DateTime.to_date(now)
    days_until_monday = rem(8 - Date.day_of_week(today), 7)
    next_monday = Date.add(today, days_until_monday)
    DateTime.new!(next_monday, ~T[08:00:00], "Etc/UTC")
  end

  defp date_range_for_digest(:daily) do
    yesterday = Date.add(Date.utc_today(), -1)
    Date.range(yesterday, yesterday)
  end

  defp date_range_for_digest(:weekly) do
    today = Date.utc_today()
    week_ago = Date.add(today, -7)
    Date.range(week_ago, Date.add(today, -1))
  end
end
