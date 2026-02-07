defmodule Plausible.Insights.AttributionAnalyzer do
  @moduledoc """
  Marketing attribution analysis for ROI evaluation and budget optimization.
  Analyzes UTM parameters, conversions, and revenue to recommend budget shifts.
  """

  alias Plausible.Insights.LLM
  
  @type channel :: %{
    source: String.t(),
    medium: String.t(),
    campaign: String.t() | nil,
    visitors: integer(),
    conversions: integer(),
    revenue: float(),
    cost: float()
  }

  @type roi_result :: %{
    channel: String.t(),
    roi: float(),
    cpa: float(),
    roas: float(),
    conversion_rate: float(),
    revenue_share: float(),
    performance: atom()
  }

  @type budget_recommendation :: %{
    channel: String.t(),
    action: atom(),
    current_spend: float(),
    recommended_change: float(),
    reason: String.t(),
    expected_impact: map()
  }

  @type analysis_result :: %{
    summary: map(),
    channel_performance: list(roi_result()),
    top_performers: list(String.t()),
    underperformers: list(String.t()),
    budget_recommendations: list(budget_recommendation()),
    attribution_insights: list(String.t())
  }

  @doc "Analyze marketing channels and generate recommendations."
  @spec analyze(list(channel()), map()) :: {:ok, analysis_result()}
  def analyze(channels, opts \\ %{}) do
    total_budget = opts[:total_budget] || Enum.reduce(channels, 0, &(&1.cost + &2))
    llm_enabled = Map.get(opts, :llm_enabled, false)

    with :ok <- validate_input(channels) do
      # Calculate ROI for each channel
      performance = channels
      |> Enum.map(&calculate_channel_roi(&1, channels))
      |> Enum.sort_by(&(-&1.roi))
      
      # Categorize channels
      {top, under} = categorize_channels(performance)
      
      # Generate budget recommendations
      recommendations = generate_budget_recommendations(performance, total_budget)
      
      # Generate insights
      insights = generate_insights(performance, channels)
      
      base_result = %{
        summary: build_summary(channels, performance),
        channel_performance: performance,
        top_performers: top,
        underperformers: under,
        budget_recommendations: recommendations,
        attribution_insights: insights
      }
      
      if llm_enabled do
        enrich_with_llm(base_result, opts)
      else
        {:ok, base_result}
      end
    else
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_input(channels) do
    if is_list(channels) and length(channels) > 0 do
      :ok
    else
      {:error, "Must provide at least one channel"}
    end
  end

  defp enrich_with_llm(result, opts) do
    llm_data = %{
      channel_performance: result.channel_performance
    }

    case LLM.attribution_analysis(llm_data, Keyword.new(opts)) do
      {:ok, llm_response} ->
        # Merge LLM budget recommendations
        merged_recs = (result.budget_recommendations ++ Map.get(llm_response, :budget_recommendations, []))
                      |> Enum.uniq_by(& &1.channel)
                      |> Enum.take(5)
        
        {:ok, %{result | 
          budget_recommendations: merged_recs,
          attribution_insights: [llm_response.summary | result.attribution_insights]
        }}
        
      _ -> {:ok, result}
    end
  end

  # Calculate ROI metrics for a channel
  defp calculate_channel_roi(channel, all_channels) do
    total_revenue = Enum.reduce(all_channels, 0, &(&1.revenue + &2))
    
    roi = if channel.cost > 0, do: (channel.revenue - channel.cost) / channel.cost * 100, else: 0.0
    cpa = if channel.conversions > 0, do: channel.cost / channel.conversions, else: 0.0
    roas = if channel.cost > 0, do: channel.revenue / channel.cost, else: 0.0
    conv_rate = if channel.visitors > 0, do: channel.conversions / channel.visitors * 100, else: 0.0
    rev_share = if total_revenue > 0, do: channel.revenue / total_revenue * 100, else: 0.0
    
    performance = cond do
      roi > 200 -> :excellent
      roi > 100 -> :good
      roi > 50 -> :average
      roi > 0 -> :poor
      true -> :negative
    end
    
    %{
      channel: build_channel_name(channel),
      source: channel.source,
      medium: channel.medium,
      campaign: channel.campaign,
      visitors: channel.visitors,
      conversions: channel.conversions,
      revenue: Float.round(channel.revenue, 2),
      cost: Float.round(channel.cost, 2),
      roi: Float.round(roi, 2),
      cpa: Float.round(cpa, 2),
      roas: Float.round(roas, 2),
      conversion_rate: Float.round(conv_rate, 2),
      revenue_share: Float.round(rev_share, 2),
      performance: performance
    }
  end

  defp build_channel_name(%{source: s, medium: m, campaign: nil}), do: "#{s} / #{m}"
  defp build_channel_name(%{source: s, medium: m, campaign: c}), do: "#{s} / #{m} / #{c}"

  # Categorize by performance
  defp categorize_channels(performance) do
    top = performance
    |> Enum.filter(&(&1.performance in [:excellent, :good]))
    |> Enum.map(& &1.channel)
    |> Enum.take(5)
    
    under = performance
    |> Enum.filter(&(&1.performance in [:poor, :negative]))
    |> Enum.map(& &1.channel)
    
    {top, under}
  end

  # Generate budget shift recommendations
  defp generate_budget_recommendations(performance, total_budget) do
    performance
    |> Enum.map(fn ch ->
      {action, change, reason, impact} = recommend_for_channel(ch, performance, total_budget)
      
      %{
        channel: ch.channel,
        action: action,
        current_spend: ch.cost,
        recommended_change: Float.round(change, 2),
        new_spend: Float.round(ch.cost + change, 2),
        reason: reason,
        expected_impact: impact
      }
    end)
    |> Enum.filter(&(&1.action != :maintain))
    |> Enum.sort_by(&abs(&1.recommended_change), :desc)
    |> Enum.take(5)
  end

  defp recommend_for_channel(ch, all_performance, total_budget) do
    avg_roi = Enum.reduce(all_performance, 0, &(&1.roi + &2)) / max(length(all_performance), 1)
    
    cond do
      # Excellent performer -> increase budget significantly
      ch.roi > 200 and ch.roas > 3 ->
        increase = ch.cost * 0.30
        {:increase, increase, 
         "Exceptional ROI (#{ch.roi}%). Scale this channel.",
         %{expected_additional_revenue: Float.round(increase * ch.roas, 2)}}
      
      # Good performer -> increase budget moderately
      ch.roi > 100 and ch.roas > 2 ->
        increase = ch.cost * 0.15
        {:increase, increase,
         "Strong performance. Test higher spend gradually.",
         %{expected_additional_revenue: Float.round(increase * ch.roas, 2)}}
      
      # Negative ROI -> reduce or pause
      ch.roi < 0 ->
        decrease = ch.cost * 0.50
        {:decrease, -decrease,
         "Negative ROI. Reduce spend and optimize targeting.",
         %{savings: Float.round(decrease, 2)}}
      
      # Poor performer below average
      ch.roi < avg_roi * 0.5 and ch.cost > total_budget * 0.10 ->
        decrease = ch.cost * 0.25
        {:decrease, -decrease,
         "Underperforming vs average. Reallocate to better channels.",
         %{savings: Float.round(decrease, 2)}}
      
      # Average -> maintain
      true ->
        {:maintain, 0.0, "Performing at expected level.", %{}}
    end
  end

  # Generate attribution insights
  defp generate_insights(performance, channels) do
    insights = []
    
    # Top performer insight
    top = Enum.max_by(performance, & &1.roi, fn -> nil end)
    insights = if top && top.roi > 100 do
      ["#{top.channel} is your best channel with #{top.roi}% ROI and #{top.roas}x ROAS." | insights]
    else
      insights
    end
    
    # Revenue concentration insight
    top_revenue = performance |> Enum.take(3) |> Enum.reduce(0, &(&1.revenue_share + &2))
    insights = if top_revenue > 70 do
      ["Top 3 channels drive #{Float.round(top_revenue, 1)}% of revenue. Consider diversifying." | insights]
    else
      insights
    end
    
    # CPA comparison
    cpas = Enum.map(performance, & &1.cpa) |> Enum.filter(&(&1 > 0))
    if length(cpas) > 1 do
      avg_cpa = Enum.sum(cpas) / length(cpas)
      best_cpa = Enum.min(cpas)
      if avg_cpa > best_cpa * 2 do
        ["CPA varies widely (#{Float.round(best_cpa, 2)} to #{Float.round(Enum.max(cpas), 2)}). Optimize high-CPA channels." | insights]
      else
        insights
      end
    else
      insights
    end
    
    # Negative ROI warning
    negative = Enum.filter(performance, &(&1.roi < 0))
    insights = if length(negative) > 0 do
      total_loss = Enum.reduce(negative, 0, &((&1.cost - &1.revenue) + &2))
      ["#{length(negative)} channels have negative ROI, losing $#{Float.round(total_loss, 2)} total." | insights]
    else
      insights
    end
    
    Enum.reverse(insights) |> Enum.take(5)
  end

  # Build summary statistics
  defp build_summary(channels, performance) do
    total_spend = Enum.reduce(channels, 0, &(&1.cost + &2))
    total_revenue = Enum.reduce(channels, 0, &(&1.revenue + &2))
    total_conversions = Enum.reduce(channels, 0, &(&1.conversions + &2))
    
    %{
      total_channels: length(channels),
      total_spend: Float.round(total_spend, 2),
      total_revenue: Float.round(total_revenue, 2),
      total_conversions: total_conversions,
      overall_roi: if(total_spend > 0, do: Float.round((total_revenue - total_spend) / total_spend * 100, 2), else: 0.0),
      overall_roas: if(total_spend > 0, do: Float.round(total_revenue / total_spend, 2), else: 0.0),
      avg_cpa: if(total_conversions > 0, do: Float.round(total_spend / total_conversions, 2), else: 0.0),
      profitable_channels: Enum.count(performance, &(&1.roi > 0)),
      top_performer: Enum.max_by(performance, & &1.roi, fn -> nil end) |> get_channel_name()
    }
  end

  defp get_channel_name(nil), do: nil
  defp get_channel_name(%{channel: name}), do: name
end
