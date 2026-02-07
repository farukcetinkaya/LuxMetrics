defmodule Plausible.Insights.ActionGenerator do
  @moduledoc """
  Generates intelligent, actionable recommendations based on detected anomalies.
  
  This module converts raw anomaly data into business-friendly action items
  that help users respond effectively to metric changes.
  
  ## Features
  
  - **Pattern Matching**: Uses anomaly characteristics to select relevant actions
  - **Impact Assessment**: Rates potential impact of each action (low/medium/high)
  - **Effort Estimation**: Estimates effort required (low/medium/high)
  - **Category Classification**: Groups actions by type (investigation, optimization, etc.)
  - **Priority Ranking**: Orders actions by importance
  
  ## Action Types
  
  - `:diagnostic` - Investigate and understand the issue
  - `:optimization` - Improve existing systems
  - `:opportunity` - Capitalize on positive trends
  
  ## Categories
  
  - `:investigation` - Research and analysis needed
  - `:technical` - Technical fixes required
  - `:seo` - Search engine optimization
  - `:ux` - User experience improvements
  - `:conversion` - Conversion rate optimization
  - `:growth` - Growth strategies
  - `:business` - Business decisions
  """

  # ==========================================================================
  # TYPE DEFINITIONS
  # ==========================================================================

  @type action :: %{
    id: String.t(),                    # Unique identifier
    title: String.t(),                 # Short, actionable title
    description: String.t(),           # Detailed explanation
    priority: integer(),               # 1 = highest priority
    impact: :low | :medium | :high,    # Potential impact if actioned
    effort: :low | :medium | :high,    # Effort required
    category: atom(),                  # Action category
    related_metric: atom(),            # Which metric this addresses
    action_type: atom()                # Type of action
  }

  # ==========================================================================
  # PUBLIC API
  # ==========================================================================

  @doc """
  Generate prioritized actions from detected anomalies and causes.
  
  Analyzes each anomaly and generates context-specific recommendations.
  Returns top 5 actions, sorted by priority.
  
  ## Arguments
  
  - `anomalies` - List of detected anomalies from AdvancedDetector
  - `causes` - List of probable causes from CauseAnalyzer
  - `context` - Optional additional context (unused currently)
  
  ## Example
  
      {:ok, actions} = ActionGenerator.generate(anomalies, causes)
      # => [
      #      %{id: "audit_traffic", title: "Audit Traffic Sources", priority: 1, impact: :high, ...},
      #      %{id: "check_technical", title: "Check Technical Issues", priority: 2, impact: :high, ...}
      #    ]
  """
  @spec generate(list(map()), list(map()), map()) :: {:ok, list(action())}
  def generate(anomalies, causes, context \\ %{}) do
    actions =
      anomalies
      |> Enum.flat_map(&actions_for_anomaly(&1, causes, context))  # Generate actions for each anomaly
      |> deduplicate()                                               # Remove duplicate actions
      |> prioritize()                                                # Assign priorities
      |> Enum.take(5)                                                # Return top 5
    
    {:ok, actions}
  end

  # ==========================================================================
  # PRIVATE - ACTION GENERATION BY ANOMALY TYPE
  # ==========================================================================

  # ---------------------------------------------
  # VISITORS DOWN - Traffic drop investigation
  # ---------------------------------------------
  defp actions_for_anomaly(%{metric: :visitors, direction: :down, severity: severity} = anomaly, causes, _ctx) do
    # Base actions for traffic drops
    base_actions = [
      %{
        id: "audit_traffic_sources",
        title: "Audit Traffic Sources",
        description: "Review top referrers and campaigns for performance drops. Check if any major source has significantly decreased.",
        priority: priority_for_severity(severity),
        impact: :high,
        effort: :low,
        category: :investigation,
        related_metric: :visitors,
        action_type: :diagnostic
      },
      %{
        id: "check_technical_issues",
        title: "Check for Technical Issues",
        description: "Verify site uptime, page load speeds, and tracking code functionality. Technical issues often cause sudden traffic drops.",
        priority: priority_for_severity(severity) + 1,
        impact: :high,
        effort: :medium,
        category: :technical,
        related_metric: :visitors,
        action_type: :diagnostic
      }
    ]
    
    # Add SEO-specific actions if Google is mentioned in causes
    cause_actions = causes
    |> Enum.filter(&String.contains?(String.downcase(&1.description), "google"))
    |> Enum.flat_map(fn _cause ->
      [%{
        id: "review_seo_rankings",
        title: "Review SEO Rankings",
        description: "Check Google Search Console for ranking drops, indexing issues, or manual actions that may be affecting organic traffic.",
        priority: priority_for_severity(severity),
        impact: :high,
        effort: :medium,
        category: :seo,
        related_metric: :visitors,
        action_type: :optimization
      }]
    end)
    
    base_actions ++ cause_actions
  end

  # ---------------------------------------------
  # VISITORS UP - Growth opportunity
  # ---------------------------------------------
  defp actions_for_anomaly(%{metric: :visitors, direction: :up, severity: severity}, _causes, _ctx) do
    [
      %{
        id: "identify_growth_drivers",
        title: "Identify Growth Drivers",
        description: "Analyze which traffic sources and content are driving the increase. Document successful patterns for replication.",
        priority: priority_for_severity(severity),
        impact: :high,
        effort: :low,
        category: :growth,
        related_metric: :visitors,
        action_type: :opportunity
      },
      %{
        id: "scale_successful_channels",
        title: "Scale Successful Channels",
        description: "Double down on the channels showing the best performance. Consider increasing budget or content production.",
        priority: priority_for_severity(severity) + 1,
        impact: :high,
        effort: :medium,
        category: :growth,
        related_metric: :visitors,
        action_type: :optimization
      },
      %{
        id: "optimize_conversion",
        title: "Optimize Conversion Funnel",
        description: "With increased traffic, ensure your conversion funnel is optimized to capture maximum value from new visitors.",
        priority: priority_for_severity(severity) + 2,
        impact: :high,
        effort: :high,
        category: :conversion,
        related_metric: :visitors,
        action_type: :optimization
      }
    ]
  end

  # ---------------------------------------------
  # BOUNCE RATE UP - UX issues
  # ---------------------------------------------
  defp actions_for_anomaly(%{metric: :bounce_rate, direction: :up, severity: severity}, _causes, _ctx) do
    [
      %{
        id: "review_landing_pages",
        title: "Review Landing Page Experience",
        description: "Analyze top landing pages for content relevance, load speed, and user experience issues causing visitors to leave.",
        priority: priority_for_severity(severity),
        impact: :high,
        effort: :medium,
        category: :ux,
        related_metric: :bounce_rate,
        action_type: :optimization
      },
      %{
        id: "check_traffic_quality",
        title: "Assess Traffic Quality",
        description: "Review traffic sources for quality. Paid campaigns or new referrers may be sending irrelevant visitors.",
        priority: priority_for_severity(severity) + 1,
        impact: :medium,
        effort: :low,
        category: :acquisition,
        related_metric: :bounce_rate,
        action_type: :diagnostic
      },
      %{
        id: "mobile_experience_audit",
        title: "Audit Mobile Experience",
        description: "Check mobile rendering and usability. High mobile bounce rates often indicate responsive design issues.",
        priority: priority_for_severity(severity) + 2,
        impact: :high,
        effort: :medium,
        category: :ux,
        related_metric: :bounce_rate,
        action_type: :optimization
      }
    ]
  end

  # ---------------------------------------------
  # CONVERSION RATE DOWN - Funnel issues
  # ---------------------------------------------
  defp actions_for_anomaly(%{metric: :conversion_rate, direction: :down, severity: severity}, _causes, _ctx) do
    [
      %{
        id: "audit_conversion_funnel",
        title: "Audit Conversion Funnel",
        description: "Map the entire conversion journey and identify where users are dropping off. Look for friction points and technical issues.",
        priority: priority_for_severity(severity),
        impact: :high,
        effort: :medium,
        category: :conversion,
        related_metric: :conversion_rate,
        action_type: :diagnostic
      },
      %{
        id: "ab_test_cta",
        title: "A/B Test Key CTAs",
        description: "Run A/B tests on primary call-to-action buttons, forms, and checkout processes to identify improvements.",
        priority: priority_for_severity(severity) + 1,
        impact: :high,
        effort: :high,
        category: :conversion,
        related_metric: :conversion_rate,
        action_type: :optimization
      },
      %{
        id: "review_pricing_offers",
        title: "Review Pricing and Offers",
        description: "Analyze if recent pricing changes or expired promotions are affecting conversion rates.",
        priority: priority_for_severity(severity) + 2,
        impact: :high,
        effort: :low,
        category: :business,
        related_metric: :conversion_rate,
        action_type: :diagnostic
      }
    ]
  end

  # ---------------------------------------------
  # CONVERSION RATE UP - Success to capitalize
  # ---------------------------------------------
  defp actions_for_anomaly(%{metric: :conversion_rate, direction: :up, severity: severity}, _causes, _ctx) do
    [
      %{
        id: "document_success",
        title: "Document What's Working",
        description: "Capture the current state of high-performing pages and flows before making changes. This becomes your baseline.",
        priority: priority_for_severity(severity),
        impact: :medium,
        effort: :low,
        category: :process,
        related_metric: :conversion_rate,
        action_type: :opportunity
      },
      %{
        id: "expand_success_patterns",
        title: "Apply Success Patterns",
        description: "Identify what's driving better conversion and apply those patterns to other pages and funnels.",
        priority: priority_for_severity(severity) + 1,
        impact: :high,
        effort: :medium,
        category: :conversion,
        related_metric: :conversion_rate,
        action_type: :optimization
      }
    ]
  end

  # ---------------------------------------------
  # GENERIC - Fallback for other metrics
  # ---------------------------------------------
  defp actions_for_anomaly(%{metric: metric, direction: direction, severity: severity}, _causes, _ctx) do
    # Build generic investigation action for unhandled metric/direction combos
    action_verb = if direction == :up, do: "investigate growth in", else: "diagnose decline in"
    metric_name = metric |> Atom.to_string() |> String.replace("_", " ")
    
    [%{
      id: "investigate_#{metric}",
      title: "Investigate #{String.capitalize(metric_name)} Change",
      description: "Review the #{action_verb} #{metric_name}. Check for correlating changes in other metrics and external factors.",
      priority: priority_for_severity(severity),
      impact: :medium,
      effort: :low,
      category: :investigation,
      related_metric: metric,
      action_type: :diagnostic
    }]
  end

  # ==========================================================================
  # PRIVATE - PRIORITY HELPERS
  # ==========================================================================

  # Map severity to base priority (lower = higher priority)
  defp priority_for_severity(:critical), do: 1
  defp priority_for_severity(:high), do: 2
  defp priority_for_severity(:medium), do: 3
  defp priority_for_severity(_), do: 4

  # ==========================================================================
  # PRIVATE - POST-PROCESSING
  # ==========================================================================

  # Remove duplicate actions by ID
  defp deduplicate(actions) do
    actions
    |> Enum.uniq_by(& &1.id)
  end

  # Assign final priority ranks (1 = most important)
  defp prioritize(actions) do
    actions
    |> Enum.sort_by(& &1.priority)
    |> Enum.with_index(1)
    |> Enum.map(fn {action, idx} -> %{action | priority: idx} end)
  end
end
