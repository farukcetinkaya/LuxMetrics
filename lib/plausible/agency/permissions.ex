defmodule Plausible.Agency.Permissions do
  @moduledoc """
  Role-based access control for agency features.
  Defines roles, permissions, and authorization logic.
  """

  @roles [:owner, :admin, :manager, :analyst, :client]

  @role_hierarchy %{
    owner: 5,
    admin: 4,
    manager: 3,
    analyst: 2,
    client: 1
  }

  @permissions %{
    # Billing & Organization
    manage_billing: [:owner],
    manage_subscription: [:owner],
    delete_organization: [:owner],
    
    # Team Management
    invite_users: [:owner, :admin],
    remove_users: [:owner, :admin],
    change_roles: [:owner, :admin],
    
    # Site Management
    create_sites: [:owner, :admin, :manager],
    delete_sites: [:owner, :admin],
    edit_site_settings: [:owner, :admin, :manager],
    
    # Branding (White Label)
    manage_branding: [:owner, :admin],
    view_branding: [:owner, :admin, :manager],
    
    # Reporting
    create_reports: [:owner, :admin, :manager, :analyst],
    schedule_reports: [:owner, :admin, :manager],
    delete_reports: [:owner, :admin, :manager],
    
    # Analytics Access
    view_analytics: [:owner, :admin, :manager, :analyst, :client],
    view_realtime: [:owner, :admin, :manager, :analyst],
    export_data: [:owner, :admin, :manager, :analyst],
    
    # AI Insights
    use_insights: [:owner, :admin, :manager, :analyst],
    configure_insights: [:owner, :admin],
    
    # API Access
    manage_api_keys: [:owner, :admin],
    use_api: [:owner, :admin, :manager, :analyst]
  }

  @type role :: :owner | :admin | :manager | :analyst | :client
  @type permission :: atom()

  @doc "Check if a role has a specific permission."
  @spec has_permission?(role(), permission()) :: boolean()
  def has_permission?(role, permission) when role in @roles do
    allowed_roles = Map.get(@permissions, permission, [])
    role in allowed_roles
  end
  def has_permission?(_, _), do: false

  @doc "Check if user can perform action on resource."
  @spec can?(map(), permission(), map() | nil) :: boolean()
  def can?(%{role: role} = user, permission, resource \\ nil) do
    base_check = has_permission?(role, permission)
    
    # Additional resource-level checks
    case {base_check, resource} do
      {false, _} -> false
      {true, nil} -> true
      {true, %{site_id: site_id}} -> has_site_access?(user, site_id)
      {true, _} -> true
    end
  end

  @doc "Check if user has access to specific site."
  @spec has_site_access?(map(), integer()) :: boolean()
  def has_site_access?(%{role: role}, _site_id) when role in [:owner, :admin], do: true
  def has_site_access?(%{site_access: :all}, _site_id), do: true
  def has_site_access?(%{site_access: sites}, site_id) when is_list(sites), do: site_id in sites
  def has_site_access?(_, _), do: false

  @doc "Get all permissions for a role."
  @spec permissions_for(role()) :: list(permission())
  def permissions_for(role) do
    @permissions
    |> Enum.filter(fn {_perm, roles} -> role in roles end)
    |> Enum.map(fn {perm, _} -> perm end)
  end

  @doc "Check if role1 can manage role2 (higher hierarchy)."
  @spec can_manage_role?(role(), role()) :: boolean()
  def can_manage_role?(role1, role2) do
    Map.get(@role_hierarchy, role1, 0) > Map.get(@role_hierarchy, role2, 0)
  end

  @doc "Get all available roles."
  @spec roles() :: list(role())
  def roles, do: @roles

  @doc "Get role display name."
  @spec role_display_name(role()) :: String.t()
  def role_display_name(:owner), do: "Owner"
  def role_display_name(:admin), do: "Admin"
  def role_display_name(:manager), do: "Account Manager"
  def role_display_name(:analyst), do: "Analyst"
  def role_display_name(:client), do: "Client (View Only)"

  @doc "Validate role is allowed for assignment by assigner."
  @spec validate_role_assignment(role(), role()) :: :ok | {:error, String.t()}
  def validate_role_assignment(assigner_role, target_role) do
    cond do
      target_role not in @roles -> {:error, "Invalid role"}
      target_role == :owner -> {:error, "Cannot assign owner role"}
      not can_manage_role?(assigner_role, target_role) -> {:error, "Insufficient permissions"}
      true -> :ok
    end
  end
end
