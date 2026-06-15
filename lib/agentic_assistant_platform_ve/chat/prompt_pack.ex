defmodule AgenticAssistantPlatformVe.Chat.PromptPack do
  @moduledoc """
  Behavior-neutral packing boundary for prompt layers.

  This module turns explicit prompt layer inputs into current `LLM.Message`
  structs and safe layer metadata. It does not persist prompt content.
  """

  alias AgenticAssistantPlatformVe.Chat.PromptSpec
  alias AgenticAssistantPlatformVe.Chat.PromptLayerRegistry
  alias AgenticAssistantPlatformVe.LLM.Message, as: LLMMessage
  alias AgenticAssistantPlatformVe.LLM.PromptBudget

  @window_policy "phase_50_layer_window_v1"

  defstruct messages: [],
            layers: [],
            input_hash: nil,
            input_hash_hex: nil,
            input_message_count: 0,
            input_token_estimate: 0,
            tier_hashes: %{}

  def layer(%PromptSpec{} = spec, content, opts \\ []) when is_list(opts) do
    %{
      spec: spec,
      content: content,
      role: Keyword.get(opts, :role),
      priority: Keyword.get(opts, :priority, spec.priority),
      metadata: Keyword.get(opts, :metadata, %{})
    }
  end

  def build(layers, opts \\ [])

  def build(layers, opts) when is_list(layers) do
    with {:ok, prepared_layers} <- prepare_layers(layers),
         {:ok, messages} <- build_messages(prepared_layers, opts) do
      input_hash = input_hash(messages)

      {:ok,
       %__MODULE__{
         messages: messages,
         layers: Enum.map(messages, &layer_metadata/1),
         input_hash: input_hash,
         input_hash_hex: Base.encode16(input_hash, case: :lower),
         input_message_count: length(messages),
         input_token_estimate: PromptBudget.messages_tokens(messages),
         tier_hashes: tier_hashes(messages)
       }}
    end
  end

  def build(_layers, _opts), do: {:error, :invalid_layers}

  def build!(layers, opts \\ []) do
    case build(layers, opts) do
      {:ok, pack} -> pack
      {:error, reason} -> raise ArgumentError, "invalid prompt pack: #{inspect(reason)}"
    end
  end

  def enforce_window(messages, budget, opts \\ [])

  def enforce_window(messages, %PromptBudget{} = budget, _opts) when is_list(messages) do
    hard_cap_tokens = budget.hard_input_cap_tokens

    rows =
      messages
      |> Enum.with_index()
      |> Enum.map(&window_row/1)

    required_rows = Enum.filter(rows, & &1.required?)
    required_tokens = rows_tokens(required_rows)

    if required_tokens > hard_cap_tokens do
      {:error,
       {:required_prompt_layers_exceed_hard_cap,
        window_metadata(rows, [], rows, hard_cap_tokens, required_tokens)}}
    else
      {selected_optional, omitted_optional} =
        rows
        |> Enum.reject(& &1.required?)
        |> select_optional_rows(hard_cap_tokens - required_tokens)

      selected_rows =
        (required_rows ++ selected_optional)
        |> Enum.sort_by(& &1.index)

      omitted_rows =
        omitted_optional
        |> Enum.sort_by(& &1.index)

      selected_messages = Enum.map(selected_rows, & &1.message)

      {:ok,
       %{
         messages: selected_messages,
         metadata:
           window_metadata(rows, selected_rows, omitted_rows, hard_cap_tokens, required_tokens)
       }}
    end
  end

  def enforce_window(messages, opts, window_opts) when is_list(messages) and is_list(opts),
    do: enforce_window(messages, PromptBudget.new(opts), window_opts)

  def enforce_window(messages, _budget, opts) when is_list(messages),
    do: enforce_window(messages, PromptBudget.new(), opts)

  defp prepare_layers(layers) do
    layers
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {layer, index}, {:ok, acc} ->
      case normalize_layer(layer, index) do
        {:ok, layer} -> {:cont, {:ok, [layer | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, layers} ->
        layers =
          layers
          |> Enum.reverse()
          |> Enum.sort_by(&{&1.priority, &1.index})

        {:ok, layers}

      error ->
        error
    end
  end

  defp normalize_layer(%{spec: %PromptSpec{} = spec} = layer, index) do
    with :ok <- prompt_input_spec?(spec),
         {:ok, role} <- message_role(spec, Map.get(layer, :role)),
         {:ok, metadata} <- metadata(Map.get(layer, :metadata, %{})),
         {:ok, priority} <- priority(Map.get(layer, :priority, spec.priority)) do
      {:ok,
       %{
         spec: spec,
         role: role,
         content: Map.get(layer, :content),
         metadata: metadata,
         priority: priority,
         index: index
       }}
    end
  end

  defp normalize_layer(_layer, _index), do: {:error, :invalid_layer}

  defp prompt_input_spec?(%PromptSpec{tier: :model_output}) do
    {:error, :model_output_cannot_be_packed_as_prompt_input}
  end

  defp prompt_input_spec?(_spec), do: :ok

  defp message_role(%PromptSpec{role: :mixed}, nil),
    do: {:error, :mixed_role_requires_message_role}

  defp message_role(%PromptSpec{role: :mixed}, role), do: normalize_message_role(role)
  defp message_role(%PromptSpec{role: role}, nil), do: normalize_message_role(role)
  defp message_role(_spec, role), do: normalize_message_role(role)

  defp normalize_message_role(role) when role in [:system, :user, :assistant, :tool],
    do: {:ok, Atom.to_string(role)}

  defp normalize_message_role(role) when role in ["system", "user", "assistant", "tool"],
    do: {:ok, role}

  defp normalize_message_role(:model), do: {:error, :model_role_cannot_be_packed}
  defp normalize_message_role(:mixed), do: {:error, :mixed_role_requires_message_role}
  defp normalize_message_role(nil), do: {:error, :missing_message_role}
  defp normalize_message_role(role), do: {:error, {:invalid_message_role, role}}

  defp metadata(metadata) when is_map(metadata), do: {:ok, Map.new(metadata)}
  defp metadata(_metadata), do: {:error, :invalid_metadata}

  defp priority(priority) when is_integer(priority) and priority >= 0, do: {:ok, priority}
  defp priority(priority), do: {:error, {:invalid_priority, priority}}

  defp build_messages(layers, opts) do
    layers
    |> Enum.reduce_while({:ok, []}, fn layer, {:ok, acc} ->
      case message(layer, opts) do
        {:ok, message} -> {:cont, {:ok, [message | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, messages} -> {:ok, Enum.reverse(messages)}
      error -> error
    end
  end

  defp message(layer, opts) do
    metadata =
      layer.metadata
      |> Map.merge(layer_metadata_for_message(layer.spec))
      |> maybe_put_pack_source(Keyword.get(opts, :source))

    LLMMessage.new(layer.role, layer.content, metadata)
  end

  defp layer_metadata_for_message(%PromptSpec{} = spec) do
    %{
      "context_layer" => spec.current_layer || spec.id,
      "prompt_layer_id" => spec.id,
      "prompt_layer_version" => spec.version,
      "prompt_layer_owner" => spec.owner,
      "prompt_layer_phase" => Atom.to_string(spec.phase),
      "prompt_layer_tier" => Atom.to_string(spec.tier),
      "prompt_layer_format" => Atom.to_string(spec.format),
      "prompt_layer_persistence_policy" => Atom.to_string(spec.persistence_policy),
      "prompt_layer_required" => required_spec?(spec)
    }
  end

  defp maybe_put_pack_source(metadata, nil), do: metadata

  defp maybe_put_pack_source(metadata, source),
    do: Map.put(metadata, "prompt_pack_source", source)

  defp layer_metadata(%LLMMessage{} = message) do
    token_estimate = PromptBudget.messages_tokens([message])

    %{
      "layer" => message.metadata["context_layer"],
      "layer_id" => message.metadata["prompt_layer_id"],
      "version" => message.metadata["prompt_layer_version"],
      "owner" => message.metadata["prompt_layer_owner"],
      "phase" => message.metadata["prompt_layer_phase"],
      "tier" => message.metadata["prompt_layer_tier"],
      "format" => message.metadata["prompt_layer_format"],
      "role" => message.role,
      "token_estimate" => token_estimate,
      "content_sha256" => content_hash(message.content)
    }
  end

  defp content_hash(content) do
    content
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp tier_hashes(messages) do
    messages
    |> Enum.group_by(&message_tier/1)
    |> Map.new(fn {tier, tier_messages} ->
      {tier <> "_hash", tier_hash(tier_messages)}
    end)
    |> Map.take(["stable_hash", "context_hash", "volatile_hash"])
  end

  defp tier_hash(messages) do
    messages
    |> Enum.map(fn message ->
      %{
        layer: message.metadata["context_layer"],
        layer_id: message.metadata["prompt_layer_id"],
        role: message.role,
        content_sha256: content_hash(message.content)
      }
    end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp window_row({%LLMMessage{} = message, index}) do
    %{
      message: message,
      index: index,
      layer: message.metadata["context_layer"] || "unclassified",
      tier: message_tier(message),
      role: message.role,
      token_estimate: PromptBudget.messages_tokens([message]),
      required?: required_message?(message)
    }
  end

  defp message_tier(%LLMMessage{} = message) do
    case message.metadata["prompt_layer_tier"] do
      tier when tier in ["stable", "context", "volatile"] ->
        tier

      _other ->
        message
        |> Map.get(:metadata, %{})
        |> Map.get("context_layer")
        |> tier_for_layer()
    end
  end

  defp tier_for_layer(layer) when is_binary(layer) do
    layer
    |> PromptLayerRegistry.by_current_layer()
    |> List.first()
    |> case do
      %PromptSpec{tier: tier} -> Atom.to_string(tier)
      _other -> "volatile"
    end
  end

  defp tier_for_layer(_layer), do: "volatile"

  defp required_message?(%LLMMessage{} = message) do
    message.metadata["prompt_layer_required"] == true or
      message.metadata["prompt_layer_required"] == "true" or
      message_tier(message) == "stable" or
      message.metadata["context_layer"] == "latest_user_message"
  end

  defp required_spec?(%PromptSpec{tier: :stable}), do: true
  defp required_spec?(%PromptSpec{current_layer: "latest_user_message"}), do: true
  defp required_spec?(_spec), do: false

  defp select_optional_rows(rows, available_tokens) do
    rows
    |> Enum.sort_by(&{optional_tier_rank(&1.tier), &1.index})
    |> Enum.reduce({[], [], available_tokens}, fn row, {selected, omitted, remaining} ->
      if row.token_estimate <= remaining do
        {[row | selected], omitted, remaining - row.token_estimate}
      else
        {selected, [row | omitted], remaining}
      end
    end)
    |> then(fn {selected, omitted, _remaining} ->
      {Enum.reverse(selected), Enum.reverse(omitted)}
    end)
  end

  defp optional_tier_rank("context"), do: 0
  defp optional_tier_rank("stable"), do: 1
  defp optional_tier_rank("volatile"), do: 2
  defp optional_tier_rank(_tier), do: 3

  defp rows_tokens(rows) do
    rows
    |> Enum.map(& &1.token_estimate)
    |> Enum.sum()
  end

  defp window_metadata(all_rows, selected_rows, omitted_rows, hard_cap_tokens, required_tokens) do
    %{
      "policy" => @window_policy,
      "hard_input_cap_tokens" => hard_cap_tokens,
      "input_token_estimate_before_window" => rows_tokens(all_rows),
      "input_token_estimate_after_window" => rows_tokens(selected_rows),
      "required_token_estimate" => required_tokens,
      "selected_message_count" => length(selected_rows),
      "omitted_count" => length(omitted_rows),
      "omitted_token_estimate" => rows_tokens(omitted_rows),
      "omitted_layers" => Enum.map(omitted_rows, &window_manifest_entry/1)
    }
  end

  defp window_manifest_entry(row) do
    %{
      "layer" => row.layer,
      "tier" => row.tier,
      "role" => row.role,
      "token_estimate" => row.token_estimate,
      "required" => row.required?,
      "reason" => if(row.required?, do: "required_overflow", else: "optional_overflow")
    }
  end

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
