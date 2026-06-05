defmodule ChatbotHubVe.Chat.PromptPack do
  @moduledoc """
  Behavior-neutral packing boundary for prompt layers.

  This module turns explicit prompt layer inputs into current `LLM.Message`
  structs and safe layer metadata. It does not persist prompt content.
  """

  alias ChatbotHubVe.Chat.PromptSpec
  alias ChatbotHubVe.LLM.Message, as: LLMMessage
  alias ChatbotHubVe.LLM.PromptBudget

  defstruct messages: [],
            layers: [],
            input_hash: nil,
            input_hash_hex: nil,
            input_message_count: 0,
            input_token_estimate: 0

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
         input_token_estimate: PromptBudget.messages_tokens(messages)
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
      "prompt_layer_persistence_policy" => Atom.to_string(spec.persistence_policy)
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

  defp input_hash(messages) do
    messages
    |> Enum.map(fn message -> {message.role, message.content} end)
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
  end
end
