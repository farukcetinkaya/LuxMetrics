defmodule Plausible.Insights.NotifierEmail do
  @moduledoc """
  Email templates for AI insights notifications.
  """

  import Bamboo.Email
  import Plausible.Email.Template
  alias Plausible.Email.PlausibleMailer

  @doc """
  Generate an alert email for critical anomalies.
  """
  def alert_email(user, site, anomalies) do
    priority_anomaly = Enum.at(anomalies, 0)
    anomaly_count = length(anomalies)
    
    subject = build_alert_subject(priority_anomaly, site.domain)
    
    base_email()
    |> to(user.email)
    |> subject(subject)
    |> render_html(:insights_alert, %{
      user: user,
      site: site,
      anomalies: anomalies,
      priority_anomaly: priority_anomaly,
      anomaly_count: anomaly_count,
      dashboard_url: dashboard_url(site)
    })
  end

  @doc """
  Generate a digest email with insights summary.
  """
  def digest_email(user, site, insights, digest_type) do
    period_name = period_name_for_digest(digest_type)
    
    base_email()
    |> to(user.email)
    |> subject("#{period_name} Analytics Insights for #{site.domain}")
    |> render_html(:insights_digest, %{
      user: user,
      site: site,
      insights: insights,
      digest_type: digest_type,
      period_name: period_name,
      dashboard_url: dashboard_url(site)
    })
  end

  # Private Functions

  defp base_email do
    new_email()
    |> from(PlausibleMailer.from_address())
    |> put_header("X-Priority", "1")
    |> tag("insights")
  end

  defp build_alert_subject(anomaly, domain) do
    direction = if anomaly.direction == :up, do: "↑ Spike", else: "↓ Drop"
    metric = anomaly.metric |> Atom.to_string() |> String.replace("_", " ") |> String.capitalize()
    
    "🚨 #{direction} in #{metric} detected on #{domain}"
  end

  defp period_name_for_digest(:daily), do: "Daily"
  defp period_name_for_digest(:weekly), do: "Weekly"

  defp dashboard_url(site) do
    PlausibleWeb.Endpoint.url() <> "/#{site.domain}"
  end

  defp render_html(email, template, assigns) do
    html_body(email, build_html_content(template, assigns))
  end

  defp build_html_content(:insights_alert, assigns) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="UTF-8">
      <meta name="viewport" content="width=device-width, initial-scale=1.0">
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 0; padding: 0; background: #f4f4f5; }
        .container { max-width: 600px; margin: 20px auto; background: white; border-radius: 12px; overflow: hidden; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .header { background: linear-gradient(135deg, #6366f1 0%, #8b5cf6 100%); color: white; padding: 32px; text-align: center; }
        .header h1 { margin: 0; font-size: 24px; font-weight: 600; }
        .header p { margin: 8px 0 0; opacity: 0.9; font-size: 14px; }
        .content { padding: 32px; }
        .alert-badge { display: inline-block; padding: 4px 12px; border-radius: 999px; font-size: 12px; font-weight: 600; text-transform: uppercase; }
        .alert-critical { background: #fef2f2; color: #dc2626; }
        .alert-high { background: #fff7ed; color: #ea580c; }
        .anomaly-card { background: #f9fafb; border-radius: 8px; padding: 20px; margin: 16px 0; border-left: 4px solid #6366f1; }
        .anomaly-metric { font-size: 14px; color: #6b7280; margin-bottom: 8px; }
        .anomaly-value { font-size: 28px; font-weight: 700; color: #111827; }
        .anomaly-change { font-size: 16px; margin-left: 8px; }
        .change-up { color: #059669; }
        .change-down { color: #dc2626; }
        .cta-button { display: inline-block; background: linear-gradient(135deg, #6366f1 0%, #8b5cf6 100%); color: white; text-decoration: none; padding: 14px 28px; border-radius: 8px; font-weight: 600; margin-top: 24px; }
        .footer { padding: 24px 32px; background: #f9fafb; text-align: center; color: #6b7280; font-size: 12px; }
      </style>
    </head>
    <body>
      <div class="container">
        <div class="header">
          <h1>🚨 Anomaly Alert</h1>
          <p>#{assigns.site.domain}</p>
        </div>
        <div class="content">
          <span class="alert-badge alert-#{assigns.priority_anomaly.severity}">#{assigns.priority_anomaly.severity}</span>
          
          <div class="anomaly-card">
            <div class="anomaly-metric">#{format_metric(assigns.priority_anomaly.metric)}</div>
            <div class="anomaly-value">
              #{format_number(assigns.priority_anomaly.value)}
              <span class="anomaly-change #{if assigns.priority_anomaly.direction == :up, do: "change-up", else: "change-down"}">
                #{if assigns.priority_anomaly.direction == :up, do: "↑", else: "↓"} #{abs(assigns.priority_anomaly.deviation)}%
              </span>
            </div>
            <p style="color: #6b7280; margin-top: 12px;">
              Baseline: #{format_number(assigns.priority_anomaly.baseline)} • 
              Confidence: #{trunc(assigns.priority_anomaly.confidence * 100)}%
            </p>
          </div>
          
          #{if assigns.anomaly_count > 1, do: "<p style='color: #6b7280;'>+ #{assigns.anomaly_count - 1} more anomalies detected</p>", else: ""}
          
          <a href="#{assigns.dashboard_url}" class="cta-button">View Full Dashboard →</a>
        </div>
        <div class="footer">
          <p>You're receiving this because you enabled anomaly alerts for #{assigns.site.domain}</p>
        </div>
      </div>
    </body>
    </html>
    """
  end

  defp build_html_content(:insights_digest, assigns) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="UTF-8">
      <meta name="viewport" content="width=device-width, initial-scale=1.0">
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 0; padding: 0; background: #f4f4f5; }
        .container { max-width: 600px; margin: 20px auto; background: white; border-radius: 12px; overflow: hidden; box-shadow: 0 4px 6px rgba(0,0,0,0.1); }
        .header { background: linear-gradient(135deg, #6366f1 0%, #8b5cf6 100%); color: white; padding: 32px; text-align: center; }
        .header h1 { margin: 0; font-size: 24px; font-weight: 600; }
        .content { padding: 32px; }
        .summary-box { background: linear-gradient(135deg, #f0f9ff 0%, #e0f2fe 100%); border-radius: 12px; padding: 24px; margin-bottom: 24px; }
        .summary-box p { margin: 0; color: #0369a1; line-height: 1.6; }
        .section-title { font-size: 16px; font-weight: 600; color: #111827; margin: 24px 0 12px; }
        .anomaly-row { display: flex; justify-content: space-between; padding: 12px 0; border-bottom: 1px solid #e5e7eb; }
        .action-card { background: #f9fafb; border-radius: 8px; padding: 16px; margin: 8px 0; }
        .action-priority { display: inline-block; width: 24px; height: 24px; background: #6366f1; color: white; border-radius: 50%; text-align: center; line-height: 24px; font-weight: 600; font-size: 12px; margin-right: 12px; }
        .cta-button { display: inline-block; background: linear-gradient(135deg, #6366f1 0%, #8b5cf6 100%); color: white; text-decoration: none; padding: 14px 28px; border-radius: 8px; font-weight: 600; margin-top: 24px; }
        .footer { padding: 24px 32px; background: #f9fafb; text-align: center; color: #6b7280; font-size: 12px; }
      </style>
    </head>
    <body>
      <div class="container">
        <div class="header">
          <h1>📊 #{assigns.period_name} Analytics Digest</h1>
          <p>#{assigns.site.domain}</p>
        </div>
        <div class="content">
          <div class="summary-box">
            <p>#{assigns.insights.summary}</p>
          </div>
          
          #{if length(assigns.insights.anomalies) > 0 do
            """
            <div class="section-title">Key Changes</div>
            #{Enum.map(assigns.insights.anomalies, fn a -> 
              """
              <div class="anomaly-row">
                <span>#{format_metric(a.metric)}</span>
                <span style="color: #{if a.direction == :up, do: "#059669", else: "#dc2626"}">
                  #{if a.direction == :up, do: "↑", else: "↓"} #{abs(a.deviation)}%
                </span>
              </div>
              """
            end) |> Enum.join("")}
            """
          else
            ""
          end}
          
          #{if length(assigns.insights.actions) > 0 do
            """
            <div class="section-title">Recommended Actions</div>
            #{Enum.take(assigns.insights.actions, 3) |> Enum.map(fn a ->
              """
              <div class="action-card">
                <span class="action-priority">#{a.priority}</span>
                <strong>#{a.title}</strong>
              </div>
              """
            end) |> Enum.join("")}
            """
          else
            ""
          end}
          
          <a href="#{assigns.dashboard_url}" class="cta-button">View Full Dashboard →</a>
        </div>
        <div class="footer">
          <p>#{assigns.period_name} digest for #{assigns.site.domain}</p>
        </div>
      </div>
    </body>
    </html>
    """
  end

  defp format_metric(metric) do
    metric
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.split(" ")
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end

  defp format_number(number) when is_float(number) do
    number
    |> Float.round(0)
    |> trunc()
    |> format_number()
  end

  defp format_number(number) when is_integer(number) do
    number
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})/, "\\1,")
    |> String.reverse()
    |> String.trim_leading(",")
  end
end
