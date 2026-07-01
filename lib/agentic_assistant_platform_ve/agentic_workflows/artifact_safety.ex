defmodule AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety do
  @moduledoc """
  Rejects unsafe workflow-builder artifacts before persistence.

  Workflow artifacts are operator-authored or compiler-produced data. They may
  describe prompt refs, schema refs, and tool grants, but they must never store
  raw prompts, messages, provider bodies, tool payloads, credentials, tokens, or
  hidden reasoning.
  """

  import Ecto.Changeset

  @unsafe_keys MapSet.new(~w(
    api_key
    authorization
    credential
    hidden_reasoning
    password
    provider_request
    provider_response
    raw_message
    raw_prompt
    reasoning_content
    reasoning_trace
    secret
    token
    token_digest
    tool_args
    tool_result
    transcript
  ))

  @token_regex ~r/(?:Bearer\s+)[A-Za-z0-9._~+\/=-]{8,}|aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+/i
  @secret_assignment_regex ~r/\b(password|secret|api[_-]?key|token)\s*[:=]\s*[^,\s]+/i

  def validate_artifact_fields(changeset, fields) when is_list(fields) do
    Enum.reduce(fields, changeset, fn field, changeset ->
      validate_change(changeset, field, fn ^field, value ->
        case unsafe_path(value) do
          nil -> []
          path -> [{field, "contains unsafe workflow artifact data at #{Enum.join(path, ".")}"}]
        end
      end)
    end)
  end

  def safe?(value), do: is_nil(unsafe_path(value))

  def unsafe_path(value), do: unsafe_path(value, [])

  defp unsafe_path(%{} = value, path) do
    Enum.find_value(value, fn {key, nested_value} ->
      normalized_key = normalize_key(key)
      current_path = path ++ [normalized_key]

      cond do
        MapSet.member?(@unsafe_keys, normalized_key) -> current_path
        true -> unsafe_path(nested_value, current_path)
      end
    end)
  end

  defp unsafe_path(value, path) when is_list(value) do
    value
    |> Enum.with_index()
    |> Enum.find_value(fn {nested_value, index} ->
      unsafe_path(nested_value, path ++ [Integer.to_string(index)])
    end)
  end

  defp unsafe_path(value, path) when is_binary(value) do
    if unsafe_string?(value), do: path ++ ["value"], else: nil
  end

  defp unsafe_path(_value, _path), do: nil

  defp unsafe_string?(value) do
    Regex.match?(@token_regex, value) or Regex.match?(@secret_assignment_regex, value)
  end

  defp normalize_key(key) do
    key
    |> to_string()
    |> String.downcase()
    |> String.replace("-", "_")
    |> String.slice(0, 120)
  end
end
