defmodule Plausible.Agency.ReportBuilder do
  @moduledoc """
  Report template builder and PDF generation for client reports.
  """

  alias Plausible.Agency.Branding

  @type section :: %{type: atom(), title: String.t(), metrics: list(atom()), options: map()}
  
  @type template :: %{
    id: String.t(),
    name: String.t(),
    sections: list(section()),
    schedule: String.t() | nil,
    recipients: list(String.t()),
    include_insights: boolean()
  }

  @available_sections [
    %{type: :overview, title: "Executive Summary", description: "Key metrics and trends"},
    %{type: :traffic, title: "Traffic Analysis", description: "Visitors, pageviews, sources"},
    %{type: :sources, title: "Traffic Sources", description: "Referrers, campaigns, UTMs"},
    %{type: :pages, title: "Top Pages", description: "Best performing content"},
    %{type: :geography, title: "Geography", description: "Countries, cities"},
    %{type: :devices, title: "Devices", description: "Browsers, OS, device types"},
    %{type: :conversions, title: "Conversions", description: "Goals, funnels, events"},
    %{type: :insights, title: "AI Insights", description: "Anomalies, recommendations"}
  ]

  @doc "Get available report sections."
  @spec available_sections() :: list(map())
  def available_sections, do: @available_sections

  @doc "Build a report from template."
  @spec build(template(), Plausible.Site.t(), Date.Range.t(), Branding.t() | nil) :: {:ok, map()}
  def build(template, site, date_range, branding \\ nil) do
    sections = Enum.map(template.sections, fn section ->
      build_section(section, site, date_range)
    end)

    report = %{
      id: UUID.uuid4(),
      template_name: template.name,
      site: site.domain,
      date_range: %{from: date_range.first, to: date_range.last},
      generated_at: DateTime.utc_now(),
      branding: format_branding(branding),
      sections: sections
    }

    {:ok, report}
  end

  defp build_section(%{type: :overview} = section, site, date_range) do
    %{
      type: :overview,
      title: section.title,
      data: %{
        visitors: fetch_metric(site, date_range, :visitors),
        pageviews: fetch_metric(site, date_range, :pageviews),
        bounce_rate: fetch_metric(site, date_range, :bounce_rate),
        visit_duration: fetch_metric(site, date_range, :visit_duration),
        trend: "+12%"  # Placeholder
      }
    }
  end

  defp build_section(%{type: :traffic} = section, site, date_range) do
    %{
      type: :traffic,
      title: section.title,
      data: %{
        daily_visitors: [],  # Time series data
        comparison: %{previous: 0, current: 0, change: 0}
      }
    }
  end

  defp build_section(%{type: :sources} = section, _site, _date_range) do
    %{type: :sources, title: section.title, data: %{top_sources: []}}
  end

  defp build_section(%{type: :pages} = section, _site, _date_range) do
    %{type: :pages, title: section.title, data: %{top_pages: []}}
  end

  defp build_section(%{type: :insights} = section, site, date_range) do
    case Plausible.Insights.generate(site, date_range, llm_enabled: false) do
      {:ok, insights} ->
        %{type: :insights, title: section.title, data: insights}
      _ ->
        %{type: :insights, title: section.title, data: %{summary: "No insights available"}}
    end
  end

  defp build_section(section, _site, _date_range) do
    %{type: section.type, title: section.title, data: %{}}
  end

  defp fetch_metric(_site, _date_range, _metric), do: 0  # Placeholder

  defp format_branding(nil), do: nil
  defp format_branding(%Branding{} = b) do
    %{
      logo_url: b.logo_url,
      primary_color: b.primary_color,
      company_name: b.email_from_name
    }
  end

  @doc "Export report to HTML (for PDF conversion)."
  @spec to_html(map()) :: String.t()
  def to_html(report) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <style>
        body { font-family: 'Inter', sans-serif; margin: 40px; }
        .header { display: flex; justify-content: space-between; margin-bottom: 40px; }
        .section { margin-bottom: 30px; page-break-inside: avoid; }
        .metric { display: inline-block; padding: 20px; background: #f8f9fa; border-radius: 8px; margin: 10px; }
        .metric-value { font-size: 32px; font-weight: bold; color: #{get_in(report, [:branding, :primary_color]) || "#5850EC"}; }
        .metric-label { font-size: 14px; color: #6b7280; }
      </style>
    </head>
    <body>
      <div class="header">
        #{if report.branding, do: "<img src='#{report.branding.logo_url}' height='40'>", else: ""}
        <div>#{report.site} | #{report.date_range.from} - #{report.date_range.to}</div>
      </div>
      #{Enum.map_join(report.sections, "", &section_to_html/1)}
    </body>
    </html>
    """
  end

  defp section_to_html(%{type: :overview, title: title, data: data}) do
    """
    <div class="section">
      <h2>#{title}</h2>
      <div class="metric"><div class="metric-value">#{data.visitors}</div><div class="metric-label">Visitors</div></div>
      <div class="metric"><div class="metric-value">#{data.pageviews}</div><div class="metric-label">Pageviews</div></div>
      <div class="metric"><div class="metric-value">#{data.bounce_rate}%</div><div class="metric-label">Bounce Rate</div></div>
    </div>
    """
  end

  defp section_to_html(%{title: title}) do
    "<div class='section'><h2>#{title}</h2><p>Data section</p></div>"
  end
end
