defmodule Plausible.Insights.PIIScrubber do
  @moduledoc """
  Sanitizes sensitive information from text before sending to LLMs.
  Redacts emails, IPs, tokens in URLs, and other PII patterns.
  """

  # Email addresses
  @email_regex ~r/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/
  
  # IPv4 addresses
  @ip_regex ~r/\b(?:\d{1,3}\.){3}\d{1,3}\b/
  
  # Sensitive URL paths (user IDs, emails in paths, tokens)
  @url_path_regex ~r/\/user\/[^\/\s]+|\/users\/[^\/\s]+|\/profile\/[^\/\s]+/i
  
  # Query params with sensitive data
  @token_regex ~r/(token|api_key|key|secret|password|auth|session|jwt|bearer)=[^&\s]+/i
  
  # UUIDs (often user/session identifiers)
  @uuid_regex ~r/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i
  
  # Credit card patterns (basic)
  @cc_regex ~r/\b(?:\d{4}[\s-]?){3}\d{4}\b/
  
  # Phone numbers (international)
  @phone_regex ~r/\b\+?[0-9]{1,4}?[-.\s]?\(?[0-9]{1,3}?\)?[-.\s]?[0-9]{1,4}[-.\s]?[0-9]{1,4}[-.\s]?[0-9]{1,9}\b/

  @doc "Scrub all PII patterns from text."
  @spec scrub(String.t() | any()) :: String.t() | any()
  def scrub(text) when is_binary(text) do
    text
    |> redact(@email_regex, "[EMAIL]")
    |> redact(@ip_regex, "[IP]")
    |> redact(@url_path_regex, "/[USER_PATH]")
    |> redact(@token_regex, "[TOKEN]")
    |> redact(@uuid_regex, "[UUID]")
    |> redact(@cc_regex, "[CC]")
    |> redact(@phone_regex, "[PHONE]")
  end
  def scrub(other), do: other

  @doc "Scrub a map recursively (for JSON payloads)."
  @spec scrub_map(map()) :: map()
  def scrub_map(map) when is_map(map) do
    Map.new(map, fn {k, v} ->
      scrubbed_value = cond do
        is_binary(v) -> scrub(v)
        is_map(v) -> scrub_map(v)
        is_list(v) -> Enum.map(v, &scrub_value/1)
        true -> v
      end
      {k, scrubbed_value}
    end)
  end

  defp scrub_value(v) when is_binary(v), do: scrub(v)
  defp scrub_value(v) when is_map(v), do: scrub_map(v)
  defp scrub_value(v), do: v

  defp redact(text, regex, replacement) do
    Regex.replace(regex, text, replacement)
  end
end
