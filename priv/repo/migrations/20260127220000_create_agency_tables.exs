defmodule Plausible.Repo.Migrations.CreateAgencyTables do
  use Ecto.Migration

  def change do
    # Agency branding for white labeling
    create table(:agency_branding) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :logo_url, :string
      add :favicon_url, :string
      add :primary_color, :string, default: "#5850EC"
      add :secondary_color, :string, default: "#4338CA"
      add :accent_color, :string, default: "#10B981"
      add :custom_domain, :string
      add :email_from_name, :string
      add :email_from_address, :string
      add :hide_plausible_branding, :boolean, default: false
      add :custom_css, :text
      add :custom_js, :text
      add :footer_text, :string

      timestamps()
    end

    create unique_index(:agency_branding, [:organization_id])
    create unique_index(:agency_branding, [:custom_domain])

    # Agency clients
    create table(:agency_clients) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :email, :string, null: false
      add :company, :string
      add :status, :string, default: "active"
      add :notes, :text
      add :monthly_fee, :decimal
      add :contract_start, :date
      add :contract_end, :date

      timestamps()
    end

    create index(:agency_clients, [:organization_id])
    create index(:agency_clients, [:status])

    # Client-site assignments
    create table(:agency_client_sites) do
      add :client_id, references(:agency_clients, on_delete: :delete_all), null: false
      add :site_id, references(:sites, on_delete: :delete_all), null: false
      add :access_level, :string, default: "view"
      add :added_at, :utc_datetime

      timestamps()
    end

    create unique_index(:agency_client_sites, [:client_id, :site_id])

    # Report templates
    create table(:agency_report_templates) do
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :sections, :jsonb, default: "[]"
      add :schedule, :string  # weekly, monthly, null for manual
      add :recipients, {:array, :string}, default: []
      add :include_insights, :boolean, default: true
      add :active, :boolean, default: true

      timestamps()
    end

    create index(:agency_report_templates, [:organization_id])

    # Generated reports
    create table(:agency_generated_reports) do
      add :template_id, references(:agency_report_templates, on_delete: :nilify_all)
      add :site_id, references(:sites, on_delete: :delete_all), null: false
      add :organization_id, references(:organizations, on_delete: :delete_all), null: false
      add :date_from, :date
      add :date_to, :date
      add :pdf_url, :string
      add :html_content, :text
      add :status, :string, default: "generating"
      add :sent_at, :utc_datetime

      timestamps()
    end

    create index(:agency_generated_reports, [:organization_id])
    create index(:agency_generated_reports, [:site_id])

    # Add role to organization memberships
    alter table(:organization_memberships) do
      add :role, :string, default: "analyst"
      add :site_access, {:array, :integer}, default: []
    end
  end
end
