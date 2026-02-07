defmodule Plausible.Insights.Webhooks do
  @moduledoc """
  Webhook integration for real-time insight notifications.
  
  Allows external systems to receive insights and anomaly alerts
  via HTTP webhooks with configurable filtering and retry logic.
  """

  require Logger

  @type webhook_config :: %{
          url: String.t(),
          secret: String.t(),
          events: list(atom()),
          enabled: boolean()
        }

  @event_types [:anomaly_detected, :critical_alert, :daily_digest, :weekly_digest]

  @doc """
  Trigger webhook for an event.
  """
  @spec trigger(Plausible.Site.t(), atom(), map()) :: :ok | {:error, term()}
  def trigger(site, event_type, payload) when event_type in @event_types do
    configs = get_webhooks_for_site(site)

    configs
    |> Enum.filter(&webhook_enabled?(&1, event_type))
    |> Enum.each(fn config ->
      Task.Supervisor.start_child(
        Plausible.TaskSupervisor,
        fn -> send_webhook(config, event_type, payload, site) end
      )
    end)

    :ok
  end

  def trigger(_, event_type, _), do: {:error, {:invalid_event_type, event_type}}

  @doc """
  Verify webhook signature for incoming requests.
  """
  @spec verify_signature(String.t(), String.t(), String.t()) :: boolean()
  def verify_signature(payload, signature, secret) do
    expected = :crypto.mac(:hmac, :sha256, secret, payload) |> Base.encode16(case: :lower)
    Plug.Crypto.secure_compare("sha256=#{expected}", signature)
  end

  @doc """
  Generate webhook signature for outgoing requests.
  """
  @spec generate_signature(String.t(), String.t()) :: String.t()
  def generate_signature(payload, secret) do
    signature = :crypto.mac(:hmac, :sha256, secret, payload) |> Base.encode16(case: :lower)
    "sha256=#{signature}"
  end

  # Private Functions

  defp send_webhook(config, event_type, payload, site) do
    body = Jason.encode!(%{
      event: event_type,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      site: %{
        domain: site.domain,
        id: site.id
      },
      data: payload
    })

    signature = generate_signature(body, config.secret)

    headers = [
      {"Content-Type", "application/json"},
      {"X-Plausible-Signature", signature},
      {"X-Plausible-Event", Atom.to_string(event_type)},
      {"User-Agent", "Plausible-Webhooks/1.0"}
    ]

    case Req.post(config.url, body: body, headers: headers, receive_timeout: 10_000) do
      {:ok, %{status: status}} when status in 200..299 ->
        Logger.info("[Webhooks] Successfully sent #{event_type} to #{config.url}")
        :ok

      {:ok, %{status: status, body: response_body}} ->
        Logger.warning("[Webhooks] Failed to send #{event_type} to #{config.url}: #{status}")
        schedule_retry(config, event_type, payload, site, 1)
        {:error, {:http_error, status, response_body}}

      {:error, reason} ->
        Logger.error("[Webhooks] Request failed for #{event_type}: #{inspect(reason)}")
        schedule_retry(config, event_type, payload, site, 1)
        {:error, reason}
    end
  end

  defp schedule_retry(_config, _event_type, _payload, _site, attempt) when attempt >= 3 do
    Logger.warning("[Webhooks] Max retry attempts reached, giving up")
    :ok
  end

  defp schedule_retry(config, event_type, payload, site, attempt) do
    delay = :timer.seconds(trunc(:math.pow(2, attempt) * 30))
    
    Process.send_after(
      self(),
      {:retry_webhook, config, event_type, payload, site, attempt + 1},
      delay
    )
  end

  defp get_webhooks_for_site(_site) do
    # In production, fetch from database
    # For now, return from application config
    Application.get_env(:plausible, :insights_webhooks, [])
  end

  defp webhook_enabled?(%{enabled: enabled, events: events}, event_type) do
    enabled && (events == :all || event_type in events)
  end

  defp webhook_enabled?(_, _), do: false
end
