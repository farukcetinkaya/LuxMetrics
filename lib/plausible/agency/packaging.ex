defmodule Plausible.Agency.Packaging do
  @moduledoc """
  Feature gating and subscription tier management.
  Defines what features are available at each pricing tier.
  """

  @tiers [:starter, :pro, :agency, :enterprise]

  @tier_config %{
    starter: %{
      name: "Starter",
      price_monthly: 9,
      price_yearly: 90,
      limits: %{
        sites: 1,
        team_members: 1,
        data_retention_months: 6,
        api_requests_daily: 100
      },
      features: [:basic_analytics, :email_reports]
    },
    pro: %{
      name: "Pro",
      price_monthly: 29,
      price_yearly: 290,
      limits: %{
        sites: 10,
        team_members: 5,
        data_retention_months: 24,
        api_requests_daily: 1000
      },
      features: [:basic_analytics, :email_reports, :ai_insights, :funnel_analysis, :api_access, :goals]
    },
    agency: %{
      name: "Agency",
      price_monthly: 99,
      price_yearly: 990,
      limits: %{
        sites: 50,
        team_members: 20,
        data_retention_months: 60,
        api_requests_daily: 10000
      },
      features: [:basic_analytics, :email_reports, :ai_insights, :funnel_analysis, :api_access,
                 :goals, :attribution, :white_label, :client_reporting, :custom_domain, :priority_support]
    },
    enterprise: %{
      name: "Enterprise",
      price_monthly: nil,  # Custom pricing
      price_yearly: nil,
      limits: %{
        sites: :unlimited,
        team_members: :unlimited,
        data_retention_months: :unlimited,
        api_requests_daily: :unlimited
      },
      features: [:all]
    }
  }

  @type tier :: :starter | :pro | :agency | :enterprise
  @type feature :: atom()

  @doc "Check if tier has access to a feature."
  @spec has_feature?(tier(), feature()) :: boolean()
  def has_feature?(tier, feature) when tier in @tiers do
    tier_features = get_in(@tier_config, [tier, :features]) || []
    :all in tier_features or feature in tier_features
  end
  def has_feature?(_, _), do: false

  @doc "Check if usage is within tier limits."
  @spec within_limits?(tier(), atom(), integer()) :: boolean()
  def within_limits?(tier, limit_type, current_value) do
    limit = get_in(@tier_config, [tier, :limits, limit_type])
    
    case limit do
      :unlimited -> true
      nil -> false
      n when is_integer(n) -> current_value < n
    end
  end

  @doc "Get tier configuration."
  @spec get_tier(tier()) :: map() | nil
  def get_tier(tier) when tier in @tiers, do: Map.get(@tier_config, tier)
  def get_tier(_), do: nil

  @doc "Get all tiers for comparison."
  @spec all_tiers() :: list(map())
  def all_tiers do
    @tiers |> Enum.map(fn tier -> Map.put(get_tier(tier), :id, tier) end)
  end

  @doc "Get upgrade path from current tier."
  @spec upgrade_options(tier()) :: list(tier())
  def upgrade_options(:starter), do: [:pro, :agency, :enterprise]
  def upgrade_options(:pro), do: [:agency, :enterprise]
  def upgrade_options(:agency), do: [:enterprise]
  def upgrade_options(:enterprise), do: []
  def upgrade_options(_), do: @tiers

  @doc "Check if upgrade is needed for feature."
  @spec requires_upgrade?(tier(), feature()) :: {boolean(), tier() | nil}
  def requires_upgrade?(current_tier, feature) do
    if has_feature?(current_tier, feature) do
      {false, nil}
    else
      # Find minimum tier with this feature
      min_tier = Enum.find(@tiers, fn tier -> has_feature?(tier, feature) end)
      {true, min_tier}
    end
  end

  @doc "Get feature gate message."
  @spec gate_message(feature()) :: String.t()
  def gate_message(:ai_insights), do: "AI Insights requires Pro plan or higher"
  def gate_message(:attribution), do: "Attribution analysis requires Agency plan"
  def gate_message(:white_label), do: "White labeling requires Agency plan"
  def gate_message(:client_reporting), do: "Client reports require Agency plan"
  def gate_message(_feature), do: "This feature requires an upgrade"
end
