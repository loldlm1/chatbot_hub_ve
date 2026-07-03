defmodule AgenticAssistantPlatformVe.LLM.AttemptPlan do
  @moduledoc """
  Safe, behavior-neutral description of one planned LLM attempt.

  The plan intentionally stores routing, retry, contract, and audit metadata
  only. It must not carry raw prompts, message lists, provider request bodies,
  provider response bodies, credentials, or tokens.
  """

  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.LLM.Request
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog

  @execution_modes ~w(direct strict_response_format response_format tool_call stream local)a

  @safe_metadata_keys MapSet.new(~w(
    attempt_type
    candidate_count
    context_budget_mode
    failure_category
    input_message_count
    input_token_estimate
    output_tokens
    phase_call_index
    phase_retry_index
    provider
    provider_name
    retry_policy
    route_candidate_id
    route_candidate_index
    route_candidate_role
    route_id
    schema_name
    schema_version
    selected_provider
    selected_model
    status
    structured_output_phase
    task
    tool_choice_value
    workflow_contract
    workflow_runtime_source
    workflow_phase
    workflow_key
    workflow_public_id
    workflow_version_public_id
    assignment_public_id
    environment
    rollout_scope
    gate_decision_public_id
    eval_run_public_id
    live_eval_run_public_id
    graph_hash
    sidecar_hash
    compiled_hash
    compiler_version
    adoption_decision
    canary_strategy
    canary_selection
    observation_status
    rollback_recommendation
    blocked_reason
  ))

  @runtime_metadata_keys ~w(
    workflow_runtime_source
    workflow_key
    workflow_public_id
    workflow_version_public_id
    assignment_public_id
    environment
    rollout_scope
    gate_decision_public_id
    eval_run_public_id
    live_eval_run_public_id
    graph_hash
    sidecar_hash
    compiled_hash
    compiler_version
    adoption_decision
    canary_strategy
    canary_selection
    observation_status
    rollback_recommendation
    blocked_reason
  )

  @sensitive_key_fragments ~w(
    authorization
    body
    credential
    header
    messages
    password
    prompt
    raw
    request
    response
    secret
    transcript
    token
  )

  @enforce_keys [:provider, :model, :execution_mode]
  # The explicit fields form the cross-provider attempt audit contract.
  # credo:disable-for-next-line Credo.Check.Warning.StructFieldAmount
  defstruct [
    :provider,
    :model,
    :requested_provider,
    :requested_model,
    :selected_provider,
    :selected_model,
    :route_id,
    :route_candidate_id,
    :route_candidate_index,
    :route_candidate_role,
    :attempt_type,
    :workflow_phase,
    :execution_mode,
    :retry_policy,
    :fallback_from_route_id,
    :fallback_reason,
    :tool_choice_value,
    :token_budget_mode,
    :max_output_tokens,
    :input_hash,
    :input_message_count,
    :schema_name,
    :schema_version,
    :schema_hash,
    candidate_route_ids: [],
    route_candidate_models: [],
    phase_retry_index: 0,
    route_retry_index: 0,
    fallback: false,
    response_format_schema_name: nil,
    response_format_strict: false,
    response_format_sent: false,
    structured_outputs_sent: false,
    tools_enabled: false,
    tools_sent: false,
    tool_choice_sent: false,
    metadata: %{}
  ]

  @type execution_mode ::
          :direct | :strict_response_format | :response_format | :tool_call | :stream | :local

  @type t :: %__MODULE__{
          provider: String.t(),
          model: String.t(),
          requested_provider: String.t() | nil,
          requested_model: String.t() | nil,
          selected_provider: String.t() | nil,
          selected_model: String.t() | nil,
          route_id: String.t() | nil,
          candidate_route_ids: [String.t()],
          route_candidate_id: String.t() | nil,
          route_candidate_index: non_neg_integer() | nil,
          route_candidate_role: String.t() | nil,
          route_candidate_models: [String.t()],
          attempt_type: String.t() | nil,
          workflow_phase: String.t() | nil,
          execution_mode: execution_mode(),
          retry_policy: String.t() | nil,
          phase_retry_index: non_neg_integer(),
          route_retry_index: non_neg_integer(),
          fallback: boolean(),
          fallback_from_route_id: String.t() | nil,
          fallback_reason: String.t() | nil,
          response_format_schema_name: String.t() | nil,
          response_format_strict: boolean(),
          response_format_sent: boolean(),
          structured_outputs_sent: boolean(),
          tools_enabled: boolean(),
          tools_sent: boolean(),
          tool_choice_sent: boolean(),
          tool_choice_value: String.t() | nil,
          token_budget_mode: String.t() | nil,
          max_output_tokens: pos_integer() | nil,
          input_hash: binary() | String.t() | nil,
          input_message_count: non_neg_integer() | nil,
          schema_name: String.t() | nil,
          schema_version: integer() | String.t() | nil,
          schema_hash: binary() | String.t() | nil,
          metadata: map()
        }

  def execution_modes, do: @execution_modes

  def new(attrs) when is_map(attrs) or is_list(attrs) do
    attrs = attrs_map(attrs)
    response_format = attr(attrs, :response_format)
    response_format_sent = structured_response_format?(response_format)
    response_format_strict = strict_response_format_value?(response_format)
    tools_enabled = truthy?(attr(attrs, :tools_enabled)) or tools_present?(attr(attrs, :tools))
    tools_sent = tools_enabled and not response_format_sent
    tool_choice_value = tool_choice_value(attr(attrs, :tool_choice))
    tool_choice_sent = tools_sent and present?(tool_choice_value)
    structured_outputs_sent = truthy?(attr(attrs, :structured_outputs))

    provider = provider_name(attr(attrs, :provider) || attr(attrs, :provider_name))
    model = string_or_nil(attr(attrs, :model))

    execution_mode =
      execution_mode(attrs, provider, response_format_sent, response_format_strict, tools_sent)

    with true <- present?(provider),
         true <- present?(model),
         true <- execution_mode in @execution_modes do
      {:ok,
       %__MODULE__{
         provider: provider,
         model: model,
         requested_provider: string_or_nil(attr(attrs, :requested_provider) || provider),
         requested_model: string_or_nil(attr(attrs, :requested_model) || model),
         selected_provider: string_or_nil(attr(attrs, :selected_provider) || provider),
         selected_model: string_or_nil(attr(attrs, :selected_model) || model),
         route_id: string_or_nil(attr(attrs, :route_id)),
         candidate_route_ids:
           route_ids(attr(attrs, :candidate_route_ids) || attr(attrs, :route_ids)),
         route_candidate_id: string_or_nil(attr(attrs, :route_candidate_id)),
         route_candidate_index: non_negative_integer(attr(attrs, :route_candidate_index)),
         route_candidate_role: string_or_nil(attr(attrs, :route_candidate_role)),
         route_candidate_models: string_list(attr(attrs, :route_candidate_models)),
         attempt_type: string_or_nil(attr(attrs, :attempt_type)),
         workflow_phase: string_or_nil(attr(attrs, :workflow_phase)),
         execution_mode: execution_mode,
         retry_policy: string_or_nil(attr(attrs, :retry_policy)),
         phase_retry_index: non_negative_integer(attr(attrs, :phase_retry_index)) || 0,
         route_retry_index: non_negative_integer(attr(attrs, :route_retry_index)) || 0,
         fallback: truthy?(attr(attrs, :fallback)),
         fallback_from_route_id: string_or_nil(attr(attrs, :fallback_from_route_id)),
         fallback_reason: string_or_nil(attr(attrs, :fallback_reason)),
         response_format_schema_name: response_format_schema_name(response_format),
         response_format_strict: response_format_strict,
         response_format_sent: response_format_sent,
         structured_outputs_sent: structured_outputs_sent,
         tools_enabled: tools_enabled,
         tools_sent: tools_sent,
         tool_choice_sent: tool_choice_sent,
         tool_choice_value: tool_choice_value,
         token_budget_mode: string_or_nil(attr(attrs, :token_budget_mode)),
         max_output_tokens: positive_integer(attr(attrs, :max_output_tokens)),
         input_hash: attr(attrs, :input_hash),
         input_message_count: non_negative_integer(attr(attrs, :input_message_count)),
         schema_name: string_or_nil(attr(attrs, :schema_name)),
         schema_version: attr(attrs, :schema_version),
         schema_hash: attr(attrs, :schema_hash),
         metadata: safe_metadata(attr(attrs, :metadata) || %{})
       }}
    else
      _invalid -> {:error, :invalid_attempt_plan}
    end
  end

  def new!(attrs) do
    case new(attrs) do
      {:ok, plan} -> plan
      {:error, reason} -> raise ArgumentError, "invalid LLM attempt plan: #{inspect(reason)}"
    end
  end

  def from_route(route, llm_opts \\ [], attrs \\ [])

  def from_route(%{request: %Request{} = request} = route, llm_opts, attrs) do
    request_metadata = request.metadata || %{}
    attrs = attrs_map(attrs)

    attrs
    |> Map.merge(%{
      provider: route[:provider_name] || route["provider_name"] || route[:provider],
      model: route[:model] || route["model"] || request.model,
      requested_provider: route[:provider_name] || route["provider_name"] || route[:provider],
      requested_model: route[:model] || route["model"] || request.model,
      selected_provider: route[:provider_name] || route["provider_name"] || route[:provider],
      selected_model: route[:model] || route["model"] || request.model,
      route_id: request_metadata["route_id"] || Keyword.get(llm_opts, :route_id),
      candidate_route_ids:
        Keyword.get(llm_opts, :candidate_route_ids) || Keyword.get(llm_opts, :route_ids, []),
      route_candidate_id: Keyword.get(llm_opts, :route_candidate_id),
      route_candidate_index: Keyword.get(llm_opts, :route_candidate_index),
      route_candidate_role: Keyword.get(llm_opts, :route_candidate_role),
      route_candidate_models: Keyword.get(llm_opts, :route_candidate_models, []),
      attempt_type: Keyword.get(llm_opts, :attempt_type) || request_metadata["workflow_phase"],
      workflow_phase: request_metadata["workflow_phase"],
      retry_policy: Keyword.get(llm_opts, :retry_policy),
      phase_retry_index: Keyword.get(llm_opts, :phase_retry_index, 0),
      route_retry_index: Keyword.get(llm_opts, :route_retry_index, 0),
      fallback_from_route_id: Keyword.get(llm_opts, :fallback_from_route_id),
      fallback: Keyword.get(llm_opts, :retry_policy) == "ordered_route_fallback",
      fallback_reason:
        Keyword.get(llm_opts, :ordered_route_fallback_reason) ||
          Keyword.get(llm_opts, :fallback_reason),
      response_format:
        Keyword.get(llm_opts, :response_format) || request_metadata["response_format"],
      structured_outputs:
        Keyword.get(llm_opts, :structured_outputs) || request_metadata["structured_outputs"],
      tools_enabled: Keyword.get(llm_opts, :tools_enabled, false),
      tools: Keyword.get(llm_opts, :tools),
      tool_choice: Keyword.get(llm_opts, :tool_choice),
      token_budget_mode: request_metadata["prompt_budget_mode"],
      max_output_tokens: request.max_output_tokens,
      input_hash: request_metadata["input_hash"],
      input_message_count: request_metadata["input_message_count"],
      metadata:
        request_metadata
        |> Map.take(@runtime_metadata_keys)
        |> Map.merge(%{
          "workflow_contract" => request_metadata["workflow_contract"],
          "phase_call_index" => Keyword.get(llm_opts, :phase_call_index)
        })
    })
    |> new()
  end

  def from_route(_route, _llm_opts, _attrs), do: {:error, :invalid_attempt_plan}

  def from_agent_memory(attrs, %Request{} = request, llm_opts \\ []) do
    attrs = attrs_map(attrs)
    request_metadata = request.metadata || %{}

    %{
      provider: Keyword.get(llm_opts, :provider) || attr(attrs, :provider),
      model: Keyword.get(llm_opts, :model) || attr(attrs, :model) || request.model,
      requested_provider: Keyword.get(llm_opts, :provider) || attr(attrs, :provider),
      requested_model: Keyword.get(llm_opts, :model) || attr(attrs, :model) || request.model,
      selected_provider: Keyword.get(llm_opts, :provider) || attr(attrs, :provider),
      selected_model: Keyword.get(llm_opts, :model) || attr(attrs, :model) || request.model,
      route_id: Keyword.get(llm_opts, :route_id),
      candidate_route_ids:
        Keyword.get(llm_opts, :candidate_route_ids) || Keyword.get(llm_opts, :route_ids, []),
      route_candidate_id: Keyword.get(llm_opts, :route_candidate_id),
      route_candidate_index: Keyword.get(llm_opts, :route_candidate_index),
      route_candidate_role: Keyword.get(llm_opts, :route_candidate_role),
      route_candidate_models: Keyword.get(llm_opts, :route_candidate_models, []),
      attempt_type: attr(attrs, :attempt_type) || "memory_derivation",
      workflow_phase: request_metadata["workflow_phase"] || "agent_memory",
      retry_policy: Keyword.get(llm_opts, :retry_policy),
      phase_retry_index: Keyword.get(llm_opts, :phase_retry_index, 0),
      route_retry_index: Keyword.get(llm_opts, :route_retry_index, 0),
      fallback_from_route_id: Keyword.get(llm_opts, :fallback_from_route_id),
      fallback: Keyword.get(llm_opts, :retry_policy) == "ordered_route_fallback",
      fallback_reason:
        Keyword.get(llm_opts, :ordered_route_fallback_reason) ||
          Keyword.get(llm_opts, :fallback_reason),
      response_format:
        Keyword.get(llm_opts, :response_format) || request_metadata["response_format"],
      structured_outputs:
        Keyword.get(llm_opts, :structured_outputs) || request_metadata["structured_outputs"],
      tools_enabled: Keyword.get(llm_opts, :tools_enabled, false),
      tool_choice: Keyword.get(llm_opts, :tool_choice),
      max_output_tokens: request.max_output_tokens,
      input_hash: attr(attrs, :input_hash) || request_metadata["input_hash"],
      input_message_count: request_metadata["input_message_count"],
      schema_name: attr(attrs, :schema_name),
      schema_version: attr(attrs, :schema_version),
      schema_hash: attr(attrs, :schema_hash),
      metadata: %{
        "task" => attr(attrs, :attempt_type) || "memory_derivation",
        "schema_name" => attr(attrs, :schema_name),
        "schema_version" => attr(attrs, :schema_version)
      }
    }
    |> new()
  end

  def strict_response_format?(%__MODULE__{response_format_strict: strict}), do: strict
  def strict_response_format?(_plan), do: false

  def tool_call?(%__MODULE__{tools_sent: true, execution_mode: :tool_call}), do: true
  def tool_call?(_plan), do: false

  defp execution_mode(attrs, provider, response_format_sent, response_format_strict, tools_sent) do
    cond do
      response_format_strict -> :strict_response_format
      response_format_sent -> :response_format
      tools_sent -> :tool_call
      truthy?(attr(attrs, :stream)) -> :stream
      provider == "local" -> :local
      true -> attr(attrs, :execution_mode) || :direct
    end
  end

  defp structured_response_format?(%{"type" => "json_schema", "json_schema" => %{} = json_schema})
       when map_size(json_schema) > 0,
       do: true

  defp structured_response_format?(_response_format), do: false

  defp strict_response_format_value?(%{"json_schema" => %{"strict" => true}}), do: true
  defp strict_response_format_value?(_response_format), do: false

  defp response_format_schema_name(%{"json_schema" => %{"name" => name}}) when is_binary(name),
    do: name

  defp response_format_schema_name(_response_format), do: nil

  defp route_ids(route_ids) do
    route_ids
    |> RouteCatalog.normalize_route_ids()
    |> Enum.take(20)
  end

  defp tools_present?(tools), do: is_list(tools) and tools != []

  defp tool_choice_value(nil), do: nil
  defp tool_choice_value(value) when is_binary(value), do: String.slice(value, 0, 80)

  defp tool_choice_value(value) when is_atom(value),
    do: value |> Atom.to_string() |> String.slice(0, 80)

  defp tool_choice_value(%{}), do: "object"
  defp tool_choice_value(value), do: value |> inspect() |> String.slice(0, 80)

  defp safe_metadata(%{} = metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      cond do
        is_nil(value) ->
          acc

        sensitive_metadata_key?(key) ->
          acc

        true ->
          Map.put(acc, key, sanitize_metadata_value(value, [key]))
      end
    end)
  end

  defp safe_metadata(_metadata), do: %{}

  defp sanitize_metadata_value(%{} = map, path) do
    map
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = key |> to_string() |> String.slice(0, 120)

      if sensitive_metadata_key?(key) do
        acc
      else
        Map.put(acc, key, sanitize_metadata_value(value, [key | path]))
      end
    end)
  end

  defp sanitize_metadata_value(values, path) when is_list(values) do
    Enum.map(Enum.take(values, 50), &sanitize_metadata_value(&1, path))
  end

  defp sanitize_metadata_value(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> String.slice(0, 500)
  end

  defp sanitize_metadata_value(value, _path)
       when is_integer(value) or is_float(value) or is_boolean(value) or is_nil(value),
       do: value

  defp sanitize_metadata_value(value, _path), do: value |> inspect() |> String.slice(0, 500)

  defp sensitive_metadata_key?(key) do
    normalized = JSONSanitizer.normalize_key(key)

    cond do
      normalized in @safe_metadata_keys ->
        false

      JSONSanitizer.sensitive_key?(normalized) ->
        true

      true ->
        Enum.any?(@sensitive_key_fragments, &String.contains?(normalized, &1))
    end
  end

  defp attrs_map(attrs) when is_map(attrs), do: attrs
  defp attrs_map(attrs) when is_list(attrs), do: Map.new(attrs)

  defp attr(attrs, key) do
    Map.get(attrs, key) || Map.get(attrs, to_string(key))
  end

  defp provider_name(nil), do: nil
  defp provider_name(provider) when is_atom(provider), do: Atom.to_string(provider)
  defp provider_name(provider) when is_binary(provider), do: String.trim(provider)
  defp provider_name(provider), do: string_or_nil(provider)

  defp string_list(values) when is_list(values) do
    values
    |> Enum.map(&string_or_nil/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.take(20)
  end

  defp string_list(_values), do: []

  defp string_or_nil(value) when is_binary(value) do
    value = String.trim(value)
    if value == "", do: nil, else: value
  end

  defp string_or_nil(nil), do: nil
  defp string_or_nil(value) when is_atom(value), do: Atom.to_string(value)
  defp string_or_nil(value), do: value |> inspect() |> String.slice(0, 180)

  defp non_negative_integer(value) when is_integer(value) and value >= 0, do: value
  defp non_negative_integer(_value), do: nil

  defp positive_integer(value) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value), do: nil

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

  defp truthy?(value), do: value in [true, "true", 1, "1"]
end
