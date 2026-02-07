defmodule Plausible.Agency.Branding do
  @moduledoc """
  White labeling configuration for agencies.
  Manages custom branding, colors, logos, and domains.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @type t :: %__MODULE__{}

  schema "agency_branding" do
    belongs_to :organization, Plausible.Auth.Organization

    field :logo_url, :string
    field :favicon_url, :string
    field :primary_color, :string, default: "#5850EC"
    field :secondary_color, :string, default: "#4338CA"
    field :accent_color, :string, default: "#10B981"
    field :custom_domain, :string
    field :email_from_name, :string
    field :email_from_address, :string
    field :hide_plausible_branding, :boolean, default: false
    field :custom_css, :string
    field :custom_js, :string
    field :footer_text, :string

    timestamps()
  end

  @required_fields []
  @optional_fields [:logo_url, :favicon_url, :primary_color, :secondary_color, :accent_color,
                    :custom_domain, :email_from_name, :email_from_address, 
                    :hide_plausible_branding, :custom_css, :custom_js, :footer_text]

  @doc "Create changeset for branding configuration."
  def changeset(branding, attrs) do
    branding
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_format(:primary_color, ~r/^#[0-9A-Fa-f]{6}$/, message: "must be valid hex color")
    |> validate_format(:secondary_color, ~r/^#[0-9A-Fa-f]{6}$/, message: "must be valid hex color")
    |> validate_format(:email_from_address, ~r/@/, message: "must be valid email")
    |> validate_custom_domain()
    |> unique_constraint(:custom_domain)
  end

  defp validate_custom_domain(changeset) do
    case get_change(changeset, :custom_domain) do
      nil -> changeset
      domain ->
        if valid_domain?(domain) do
          changeset
        else
          add_error(changeset, :custom_domain, "must be valid domain")
        end
    end
  end

  defp valid_domain?(domain) do
    Regex.match?(~r/^[a-z0-9]+([\-\.]{1}[a-z0-9]+)*\.[a-z]{2,}$/, domain)
  end

  @doc "Get CSS variables for branding."
  def css_variables(%__MODULE__{} = branding) do
    """
    :root {
      --primary-color: #{branding.primary_color};
      --secondary-color: #{branding.secondary_color};
      --accent-color: #{branding.accent_color};
    }
    #{branding.custom_css || ""}
    """
  end

  @doc "Check if branding is configured."
  def configured?(%__MODULE__{logo_url: nil, custom_domain: nil}), do: false
  def configured?(%__MODULE__{}), do: true
  def configured?(_), do: false
end
