defmodule Plausible.Insights.LLM do
  @moduledoc """
  LLM-powered analytics reasoning engine.
  
  Integrates with OpenAI and Anthropic APIs to generate natural language
  insights, explanations, and actionable recommendations.
  
  ## Supported Providers
  
  - **OpenAI**: GPT-4o-mini, GPT-4o (via INSIGHTS_LLM_PROVIDER=openai)
  - **Anthropic**: Claude 3 Haiku, Claude 3 Opus (via INSIGHTS_LLM_PROVIDER=anthropic)
  
  ## Configuration
  
  Set via environment variables:
  - `INSIGHTS_LLM_API_KEY` - API key (required)
  - `INSIGHTS_LLM_PROVIDER` - "openai" or "anthropic" (default: openai)
  - `INSIGHTS_LLM_MODEL` - Model name (default: gpt-4o-mini)
  
  ## Response Format
  
  Returns JSON with:
  ```json
  {
    "summary": "Natural language summary...",
    "anomalies": [...],
    "causes": [...],
    "actions": [...]
  }
  ```
  
  ## Cost Considerations
  
  - GPT-4o-mini: ~$0.15/1M input, $0.60/1M output
  - Claude Haiku: ~$0.25/1M input, $1.25/1M output
  
  Use rate limiting to control costs!
  """

  alias Plausible.Insights.{FeatureStore, PromptTemplates}

  # ==========================================================================
  # TYPE DEFINITIONS
  # ==========================================================================

  @type provider :: :openai | :anthropic

  # ==========================================================================
  # PUBLIC API
  # ==========================================================================

  @doc """
  Generate insights using LLM reasoning.
  
  Takes the feature store data, detected anomalies, and probable causes,
  then uses an LLM to generate natural language insights.
  
  ## Arguments
  
  - `feature_store` - Aggregated metrics from ClickHouse
  - `anomalies` - Detected anomalies from AdvancedDetector
  - `causes` - Probable causes from CauseAnalyzer
  - `opts` - Options including `:include_actions`
  
  ## Returns
  
  - `{:ok, %{summary: ..., anomalies: ..., causes: ..., actions: ...}}`
  - `{:error, :llm_disabled}` - LLM not configured
  - `{:error, {:api_error, status, body}}` - API call failed
  
  ## Example
  
      {:ok, insights} = LLM.reason(feature_store, anomalies, causes)
      IO.puts(insights.summary)
      # => "Your website traffic dropped 23% this week..."
  """
  @spec reason(FeatureStore.t(), list(map()), list(map()), keyword()) ::
          {:ok, map()} | {:error, term()}
  def reason(feature_store, anomalies, causes, opts \\ []) do
    include_actions = Keyword.get(opts, :include_actions, true)
    
    # Build the prompt using templates
    prompt = PromptTemplates.build_full_prompt(feature_store, anomalies, causes, include_actions)
    
    # Extract org context from feature_store for budget/audit (P1 fix)
    org_id = feature_store.site.organization_id || feature_store.site.id
    tier = Keyword.get(opts, :tier, :business)
    
    # Use run/2 which includes all protections (budget, PII scrub, audit)
    case run(prompt, organization_id: org_id, tier: tier, site_id: feature_store.site.id) do
      {:ok, response} -> parse_response(response)
      {:error, _} = error -> error
    end
  end

  @doc """
  Analyze conversion funnel using LLM.
  """
  def funnel_analysis(funnel_data, opts \\ []) do
    prompt = PromptTemplates.build_funnel_prompt(funnel_data)
    run_with_context(prompt, opts)
  end

  @doc """
  Analyze marketing attribution using LLM.
  """
  def attribution_analysis(attribution_data, opts \\ []) do
    prompt = PromptTemplates.build_attribution_prompt(attribution_data)
    run_with_context(prompt, opts)
  end

  defp run_with_context(prompt, opts) do
    # Extract context from opts or use defaults
    org_id = Keyword.get(opts, :organization_id)
    tier = Keyword.get(opts, :tier, :business)
    site_id = Keyword.get(opts, :site_id)

    case run(prompt, organization_id: org_id, tier: tier, site_id: site_id) do
       {:ok, response} -> {:ok, response} # Return raw string or parse if needed
       error -> error
    end
  end

  # ==========================================================================
  # PRIVATE - LLM API CALLS
  # ==========================================================================

  alias Plausible.Insights.{BudgetManager, PIIScrubber, LLM.Fuse, AuditLog}

  @doc """
  Run a prompt against the configured LLM provider.
  
  ## Options
  - `:organization_id` - Required for per-tenant budget tracking
  - `:user_id` - For audit logging
  - `:site_id` - For audit logging
  - `:tier` - Subscription tier for budget limits (default: :pro)
  """
  def run(prompt, opts \\ []) do
    org_id = Keyword.get(opts, :organization_id)
    user_id = Keyword.get(opts, :user_id)
    site_id = Keyword.get(opts, :site_id)
    tier = Keyword.get(opts, :tier, :pro)
    
    start_time = System.monotonic_time(:millisecond)
    
    Fuse.run(fn ->
      with :ok <- BudgetManager.check_budget(org_id, tier) do
        # Scrub PII from prompt
        safe_prompt = PIIScrubber.scrub(prompt)
        
        # Call provider
        result = call_llm(safe_prompt)
        
        duration = System.monotonic_time(:millisecond) - start_time
        config = get_config()
        provider = config[:provider] || "openai"
        model = config[:model] || "gpt-4o-mini"
        
        # Track cost and audit log
        case result do
          {:ok, response} ->
            # Better token estimation (3 chars ≈ 1 token)
            input_tokens = round(byte_size(safe_prompt) / 3)
            output_tokens = round(byte_size(response) / 3)
            
            cost = BudgetManager.track_cost(org_id, provider, input_tokens, output_tokens)
            
            # Audit log (async, non-blocking)
            if org_id do
              Task.start(fn ->
                AuditLog.log_llm_call(%{
                  organization_id: org_id,
                  user_id: user_id,
                  site_id: site_id,
                  provider: provider,
                  model: model,
                  input_tokens: input_tokens,
                  output_tokens: output_tokens,
                  cost_usd: Decimal.from_float(cost),
                  prompt: prompt,
                  response_status: "success",
                  duration_ms: duration
                })
              end)
            end
            
            {:ok, response}
            
          {:error, reason} = error ->
            # Log failed calls too
            if org_id do
              Task.start(fn ->
                AuditLog.log_llm_call(%{
                  organization_id: org_id,
                  user_id: user_id,
                  site_id: site_id,
                  provider: provider,
                  model: model,
                  prompt: prompt,
                  response_status: "error",
                  error_message: inspect(reason),
                  duration_ms: duration
                })
              end)
            end
            
            error
        end
      else
        {:error, :budget_exceeded} -> {:error, :budget_exceeded}
        {:error, :tier_not_allowed} -> {:error, :tier_not_allowed}
      end
    end)
  end

  # Dispatch to appropriate provider
  defp call_llm(prompt) do
    config = get_config()
    
    if config[:enabled] do
      case config[:provider] do
        "anthropic" -> call_anthropic(prompt, config)
        _ -> call_openai(prompt, config)  # Default to OpenAI
      end
    else
      {:error, :llm_disabled}
    end
  end

  # ---------------------------------------------
  # OpenAI API Call
  # Uses Chat Completions API with JSON mode
  # ---------------------------------------------
  defp call_openai(prompt, config) do
    url = "https://api.openai.com/v1/chat/completions"
    
    # Build request body
    body = %{
      model: config[:model] || "gpt-4o-mini",
      messages: [
        %{role: "system", content: PromptTemplates.system_prompt()},
        %{role: "user", content: prompt}
      ],
      response_format: %{type: "json_object"},  # Force JSON output
      temperature: 0.7  # Balance creativity and consistency
    }
    
    headers = [
      {"Authorization", "Bearer #{config[:api_key]}"},
      {"Content-Type", "application/json"}
    ]
    
    # Make API request with 30s timeout
    case Req.post(url, json: body, headers: headers, receive_timeout: 30_000) do
      {:ok, %{status: 200, body: body}} ->
        # Extract content from response
        content = get_in(body, ["choices", Access.at(0), "message", "content"])
        {:ok, content}
      
      {:ok, %{status: status, body: body}} ->
        # API error (rate limit, invalid request, etc.)
        {:error, {:api_error, status, body}}
      
      {:error, reason} ->
        # Network error
        {:error, {:request_failed, reason}}
    end
  end

  # ---------------------------------------------
  # Anthropic API Call
  # Uses Messages API
  # ---------------------------------------------
  defp call_anthropic(prompt, config) do
    url = "https://api.anthropic.com/v1/messages"
    
    body = %{
      model: config[:model] || "claude-3-haiku-20240307",
      max_tokens: 1024,
      system: PromptTemplates.system_prompt(),
      messages: [
        %{role: "user", content: prompt}
      ]
    }
    
    headers = [
      {"x-api-key", config[:api_key]},
      {"anthropic-version", "2023-06-01"},
      {"Content-Type", "application/json"}
    ]
    
    case Req.post(url, json: body, headers: headers, receive_timeout: 30_000) do
      {:ok, %{status: 200, body: body}} ->
        content = get_in(body, ["content", Access.at(0), "text"])
        {:ok, content}
      
      {:ok, %{status: status, body: body}} ->
        {:error, {:api_error, status, body}}
      
      {:error, reason} ->
        {:error, {:request_failed, reason}}
    end
  end

  # ==========================================================================
  # PRIVATE - RESPONSE PARSING
  # ==========================================================================

  # Handle nil response
  defp parse_response(nil), do: {:error, :empty_response}

  # Parse JSON response from LLM
  defp parse_response(response) when is_binary(response) do
    case Jason.decode(response) do
      {:ok, parsed} -> validate_and_format(parsed)
      {:error, _} -> {:error, :invalid_json}
    end
  end

  # Validate and format parsed response
  defp validate_and_format(parsed) when is_map(parsed) do
    result = %{
      summary: Map.get(parsed, "summary", ""),
      anomalies: Map.get(parsed, "anomalies", []) |> ensure_list(),
      causes: Map.get(parsed, "causes", []) |> ensure_list(),
      actions: Map.get(parsed, "actions", []) |> ensure_list()
    }
    
    {:ok, result}
  end

  defp validate_and_format(_), do: {:error, :invalid_format}

  # Ensure value is a list
  defp ensure_list(value) when is_list(value), do: value
  defp ensure_list(_), do: []

  # ==========================================================================
  # PRIVATE - CONFIGURATION
  # ==========================================================================

  # Get LLM configuration from application env
  defp get_config do
    Application.get_env(:plausible, __MODULE__, [])
  end
end
