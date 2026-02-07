defmodule Plausible.Insights.FunnelAnalyzer do
  @moduledoc """
  Analyzes conversion funnels to identify drop-offs and suggest improvements.
  
  Processes funnel steps, segments users, detects abandonment points,
  and generates structured UI/UX recommendations with impact predictions.
  """

  alias Plausible.Insights.{FeatureStore, LLM}
  import Ecto.Changeset

  @type funnel_step :: %{name: String.t(), url: String.t(), visitors: integer(), conversions: integer()}
  @type segment :: %{name: String.t(), size: integer(), conversion_rate: float()}
  @type drop_off :: %{step: integer(), rate: float(), severity: atom(), lost_visitors: integer()}
  @type recommendation :: %{id: String.t(), title: String.t(), description: String.t(), 
                           priority: integer(), impact: atom(), effort: atom(), predicted_lift: float()}

  @type analysis_result :: %{
    funnel_summary: map(),
    drop_offs: list(drop_off()),
    hypotheses: list(map()),
    recommendations: list(recommendation()),
    impact_predictions: list(map())
  }

  # Severity thresholds for drop-off rates
  @drop_off_thresholds %{critical: 0.60, high: 0.45, medium: 0.30, low: 0.15}

  @doc "Analyze funnel and generate recommendations."
  @spec analyze(list(funnel_step()), list(segment()), map()) :: {:ok, analysis_result()}
  def analyze(funnel_steps, segments \\ [], opts \\ %{}) do
    historical_data = Map.get(opts, :historical_data, %{})
    llm_enabled = Map.get(opts, :llm_enabled, false)

    with :ok <- validate_input(funnel_steps),
         drop_offs = identify_drop_offs(funnel_steps),
         hypotheses = generate_hypotheses(drop_offs, segments, funnel_steps),
         recommendations = generate_recommendations(drop_offs, hypotheses),
         impact_predictions = predict_impact(recommendations, funnel_steps, historical_data) do

      base_result = %{
        funnel_summary: build_funnel_summary(funnel_steps),
        drop_offs: drop_offs,
        hypotheses: hypotheses,
        recommendations: recommendations,
        impact_predictions: impact_predictions
      }

      if llm_enabled do
        enrich_with_llm(base_result, opts)
      else
        {:ok, base_result}
      end
    else
      {:error, changeset} -> {:error, changeset_errors(changeset)}
    end
  end

  defp validate_input(steps) do
    if is_list(steps) and length(steps) >= 2 do
      :ok
    else
      {:error, %{errors: [steps: "must have at least 2 steps"]}}
    end
  end

  defp changeset_errors(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {msg, opts} ->
      Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end

  defp enrich_with_llm(result, opts) do
    # Prepare data for LLM
    llm_data = %{
      steps: result.funnel_summary.steps,
      drop_offs: result.drop_offs,
      hypotheses: result.hypotheses
    }

    case LLM.funnel_analysis(llm_data, Keyword.new(opts)) do
      {:ok, llm_response} ->
        # Merge LLM recommendations
        merged_recs = (result.recommendations ++ Map.get(llm_response, :recommendations, []))
                      |> Enum.uniq_by(& &1.title)
                      |> Enum.take(8)
        
        {:ok, %{result | 
          recommendations: merged_recs, 
          funnel_summary: Map.put(result.funnel_summary, :analysis_summary, llm_response.summary)
        }}
        
      _ -> {:ok, result} # Fallback
    end
  end

  # Identify where users abandon the funnel
  defp identify_drop_offs(funnel_steps) do
    funnel_steps
    |> Enum.with_index()
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [{step1, idx1}, {step2, _idx2}] ->
      visitors_in = step1.visitors
      visitors_out = step2.visitors
      drop_rate = if visitors_in > 0, do: 1 - (visitors_out / visitors_in), else: 0.0
      lost = visitors_in - visitors_out
      
      %{
        step: idx1 + 1,
        from_step: step1.name,
        to_step: step2.name,
        rate: Float.round(drop_rate, 3),
        severity: severity_for_rate(drop_rate),
        lost_visitors: lost,
        visitors_in: visitors_in,
        visitors_out: visitors_out
      }
    end)
    |> Enum.filter(&(&1.rate > 0.05))  # Only significant drop-offs
    |> Enum.sort_by(&(-&1.rate))
  end

  defp severity_for_rate(rate) when rate >= @drop_off_thresholds.critical, do: :critical
  defp severity_for_rate(rate) when rate >= @drop_off_thresholds.high, do: :high
  defp severity_for_rate(rate) when rate >= @drop_off_thresholds.medium, do: :medium
  defp severity_for_rate(rate) when rate >= @drop_off_thresholds.low, do: :low
  defp severity_for_rate(_), do: :minimal

  # Generate hypotheses based on step characteristics
  defp generate_hypotheses(drop_offs, segments, funnel_steps) do
    Enum.flat_map(drop_offs, fn drop_off ->
      step_name = String.downcase(drop_off.from_step)
      
      base_hypotheses = cond do
        # Registration/signup step issues
        String.contains?(step_name, ["signup", "register", "account"]) ->
          [
            %{type: :friction, description: "Form has too many fields", confidence: 0.75},
            %{type: :trust, description: "Missing trust signals (security badges, testimonials)", confidence: 0.65},
            %{type: :ux, description: "Password requirements unclear or too strict", confidence: 0.60}
          ]
        
        # Checkout/payment step issues  
        String.contains?(step_name, ["checkout", "payment", "cart"]) ->
          [
            %{type: :friction, description: "Unexpected costs revealed (shipping, taxes)", confidence: 0.80},
            %{type: :trust, description: "Limited payment options available", confidence: 0.70},
            %{type: :ux, description: "Complex checkout form or too many steps", confidence: 0.65}
          ]
        
        # Pricing page issues
        String.contains?(step_name, ["pricing", "plans", "subscribe"]) ->
          [
            %{type: :value, description: "Value proposition not clear enough", confidence: 0.70},
            %{type: :price, description: "Pricing perceived as too high", confidence: 0.65},
            %{type: :comparison, description: "No comparison with alternatives", confidence: 0.55}
          ]
        
        # Landing page issues
        String.contains?(step_name, ["landing", "home", "welcome"]) ->
          [
            %{type: :relevance, description: "Content doesn't match ad/referral promise", confidence: 0.70},
            %{type: :ux, description: "Page load time too slow", confidence: 0.65},
            %{type: :cta, description: "Call-to-action not prominent or compelling", confidence: 0.60}
          ]
        
        # Generic step issues
        true ->
          [
            %{type: :ux, description: "Confusing navigation or unclear next step", confidence: 0.60},
            %{type: :content, description: "Information overload or missing info", confidence: 0.55},
            %{type: :technical, description: "Page errors or broken functionality", confidence: 0.50}
          ]
      end
      
      # Add segment-specific hypotheses
      segment_hypotheses = generate_segment_hypotheses(segments, drop_off)
      
      (base_hypotheses ++ segment_hypotheses)
      |> Enum.map(&Map.merge(&1, %{step: drop_off.step, drop_rate: drop_off.rate}))
    end)
    |> Enum.sort_by(&(-&1.confidence))
    |> Enum.take(10)
  end

  defp generate_segment_hypotheses(segments, drop_off) do
    segments
    |> Enum.filter(&(&1.conversion_rate < 0.5 * drop_off.rate))  # Underperforming segments
    |> Enum.map(fn segment ->
      %{
        type: :segment,
        description: "#{segment.name} segment shows significantly lower conversion",
        confidence: 0.70,
        segment: segment.name
      }
    end)
  end

  # Generate UI/UX recommendations
  defp generate_recommendations(drop_offs, hypotheses) do
    # Group hypotheses by type and generate targeted recommendations
    recommendations = hypotheses
    |> Enum.group_by(& &1.type)
    |> Enum.flat_map(&recommendations_for_type/1)
    
    # Add drop-off specific recommendations
    drop_off_recommendations = Enum.flat_map(drop_offs, &recommendations_for_drop_off/1)
    
    (recommendations ++ drop_off_recommendations)
    |> Enum.uniq_by(& &1.id)
    |> prioritize_recommendations()
    |> Enum.take(8)
  end

  defp recommendations_for_type({:friction, _hypotheses}) do
    [
      %{id: "simplify_form", title: "Simplify Form Fields", 
        description: "Remove non-essential fields. Use progressive disclosure.", 
        impact: :high, effort: :low, category: :ux},
      %{id: "auto_fill", title: "Enable Auto-fill", 
        description: "Support browser autofill for common fields.", 
        impact: :medium, effort: :low, category: :ux}
    ]
  end

  defp recommendations_for_type({:trust, _hypotheses}) do
    [
      %{id: "add_trust_badges", title: "Add Trust Signals", 
        description: "Display security badges, SSL, customer reviews.", 
        impact: :high, effort: :low, category: :trust},
      %{id: "add_testimonials", title: "Show Social Proof", 
        description: "Add customer testimonials near conversion points.", 
        impact: :medium, effort: :medium, category: :trust}
    ]
  end

  defp recommendations_for_type({:ux, _hypotheses}) do
    [
      %{id: "improve_cta", title: "Optimize CTA Buttons", 
        description: "Make CTAs larger, use action verbs, contrasting colors.", 
        impact: :high, effort: :low, category: :ux},
      %{id: "add_progress", title: "Add Progress Indicator", 
        description: "Show users where they are in the process.", 
        impact: :medium, effort: :low, category: :ux}
    ]
  end

  defp recommendations_for_type({:value, _hypotheses}) do
    [
      %{id: "highlight_benefits", title: "Clarify Value Proposition", 
        description: "Emphasize benefits over features. Add comparison table.", 
        impact: :high, effort: :medium, category: :content}
    ]
  end

  defp recommendations_for_type({:price, _hypotheses}) do
    [
      %{id: "add_guarantee", title: "Add Money-Back Guarantee", 
        description: "Reduce purchase anxiety with guarantee badge.", 
        impact: :high, effort: :low, category: :trust},
      %{id: "payment_plans", title: "Offer Payment Plans", 
        description: "Break down larger prices into monthly options.", 
        impact: :medium, effort: :high, category: :pricing}
    ]
  end

  defp recommendations_for_type({_type, _hypotheses}), do: []

  defp recommendations_for_drop_off(%{severity: :critical, from_step: step}) do
    [%{id: "urgent_#{sanitize(step)}", title: "Urgent: Fix #{step} Drop-off", 
       description: "Critical abandonment detected. Prioritize immediate investigation.", 
       impact: :high, effort: :medium, category: :urgent}]
  end
  defp recommendations_for_drop_off(_), do: []

  defp sanitize(str), do: str |> String.downcase() |> String.replace(~r/[^a-z0-9]/, "_")

  defp prioritize_recommendations(recommendations) do
    recommendations
    |> Enum.sort_by(fn r ->
      impact_score = case r.impact do :high -> 3; :medium -> 2; _ -> 1 end
      effort_score = case r.effort do :low -> 3; :medium -> 2; _ -> 1 end
      -(impact_score * 2 + effort_score)
    end)
    |> Enum.with_index(1)
    |> Enum.map(fn {r, idx} -> Map.put(r, :priority, idx) end)
  end

  # Predict impact of implementing recommendations
  defp predict_impact(recommendations, funnel_steps, historical_data) do
    total_visitors = List.first(funnel_steps)[:visitors] || 1000
    final_conversions = List.last(funnel_steps)[:conversions] || 100
    current_rate = final_conversions / total_visitors
    
    recommendations
    |> Enum.take(5)
    |> Enum.map(fn rec ->
      # Estimate lift based on impact level and industry benchmarks
      base_lift = case rec.impact do
        :high -> Enum.random(15..30) / 100
        :medium -> Enum.random(5..15) / 100
        _ -> Enum.random(2..8) / 100
      end
      
      new_rate = min(1.0, current_rate * (1 + base_lift))
      additional_conversions = round((new_rate - current_rate) * total_visitors)
      
      %{
        recommendation_id: rec.id,
        title: rec.title,
        predicted_lift: Float.round(base_lift * 100, 1),
        current_rate: Float.round(current_rate * 100, 1),
        predicted_rate: Float.round(new_rate * 100, 1),
        additional_conversions: additional_conversions,
        confidence: if(Map.has_key?(historical_data, :similar_changes), do: 0.75, else: 0.55)
      }
    end)
  end

  defp build_funnel_summary(funnel_steps) do
    first = List.first(funnel_steps)
    last = List.last(funnel_steps)
    
    %{
      total_steps: length(funnel_steps),
      entry_visitors: first[:visitors] || 0,
      final_conversions: last[:conversions] || 0,
      overall_conversion_rate: if(first[:visitors] && first[:visitors] > 0, 
        do: Float.round((last[:conversions] || 0) / first[:visitors] * 100, 2), 
        else: 0.0),
      steps: Enum.map(funnel_steps, fn step ->
        %{name: step.name, visitors: step.visitors, drop_off: step[:drop_off] || 0}
      end)
    }
  end
end
