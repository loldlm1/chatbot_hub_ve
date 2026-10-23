defmodule AgenticAssistantPlatformVe.AgentMemory.ContextLayer do
  @moduledoc """
  Model-facing context layer selected by AgentMemory context assembly.
  """

  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Message, as: LLMMessage
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.PromptBudget

  @roles ~w(system user assistant tool)
  @privacy_classes ~w(redacted_message safe_metadata derived)
  @sensitive_exact_keys ~w(authorization bearer token)
  @sensitive_key_fragments ~w(api_key body credential header password prompt raw request response secret transcript)

  @enforce_keys [:name, :role, :content]
  defstruct [
    :name,
    :role,
    :content,
    :token_estimate,
    :position,
    :priority,
    :source_record,
    required?: false,
    source_metadata: %{},
    privacy_class: "derived"
  ]

  def new(attrs) when is_map(attrs) or is_list(attrs) do
    attrs = Map.new(attrs)

    with {:ok, name} <- normalize_name(fetch_attr(attrs, :name)),
         {:ok, role} <- normalize_role(fetch_attr(attrs, :role, "system")),
         {:ok, content} <- normalize_content(fetch_attr(attrs, :content)),
         {:ok, privacy_class} <-
           normalize_privacy_class(fetch_attr(attrs, :privacy_class, "derived")) do
      layer = %__MODULE__{
        name: name,
        role: role,
        content: content,
        token_estimate:
          positive_integer(fetch_attr(attrs, :token_estimate), token_count(content)),
        position: nonnegative_integer(fetch_attr(attrs, :position), 0),
        priority: nonnegative_integer(fetch_attr(attrs, :priority), 100),
        required?: fetch_attr(attrs, :required?, false) == true,
        source_metadata: safe_metadata(fetch_attr(attrs, :source_metadata, %{})),
        source_record: fetch_attr(attrs, :source_record),
        privacy_class: privacy_class
      }

      {:ok, layer}
    end
  end

  def new!(attrs) do
    case new(attrs) do
      {:ok, layer} -> layer
      {:error, reason} -> raise ArgumentError, "invalid context layer: #{inspect(reason)}"
    end
  end

  def xml(attrs, tag, payload, opts \\ []) when is_binary(tag) do
    attrs
    |> Map.new()
    |> Map.put(:content, PromptXml.render(tag, payload, opts))
    |> new()
  end

  def xml!(attrs, tag, payload, opts \\ []) do
    case xml(attrs, tag, payload, opts) do
      {:ok, layer} -> layer
      {:error, reason} -> raise ArgumentError, "invalid XML context layer: #{inspect(reason)}"
    end
  end

  def from_message(%LLMMessage{} = message, attrs \\ []) do
    attrs = Map.new(attrs)

    new(
      Map.merge(
        %{
          name: message.metadata["context_layer"] || "unclassified",
          role: message.role,
          content: message.content,
          source_metadata: Map.drop(message.metadata, ["context_layer"])
        },
        attrs
      )
    )
  end

  def to_message(%__MODULE__{} = layer) do
    LLMMessage.new!(layer.role, layer.content, message_metadata(layer))
  end

  def manifest_entry(%__MODULE__{} = layer) do
    %{
      "name" => layer.name,
      "role" => layer.role,
      "token_estimate" => layer.token_estimate,
      "source_metadata" => layer.source_metadata,
      "privacy_class" => layer.privacy_class,
      "required" => layer.required?
    }
  end

  def token_count(content) when is_binary(content), do: PromptBudget.estimate_tokens(content) + 4
  def token_count(_content), do: 0

  defp message_metadata(layer) do
    layer.source_metadata
    |> Map.put("context_layer", layer.name)
    |> Map.put("context_layer_tokens", layer.token_estimate)
  end

  defp normalize_name(name) when is_binary(name) do
    name =
      name
      |> String.trim()
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9_:-]+/, "_")

    if name == "", do: {:error, :invalid_name}, else: {:ok, name}
  end

  defp normalize_name(name) when is_atom(name), do: name |> Atom.to_string() |> normalize_name()
  defp normalize_name(_name), do: {:error, :invalid_name}

  defp normalize_role(role) when role in @roles, do: {:ok, role}
  defp normalize_role(role) when is_atom(role), do: role |> Atom.to_string() |> normalize_role()
  defp normalize_role(_role), do: {:error, :invalid_role}

  defp normalize_content(content) when is_binary(content) do
    content =
      content
      |> Redactor.redact()
      |> elem(0)
      |> String.trim()

    if content == "", do: {:error, :empty_content}, else: {:ok, content}
  end

  defp normalize_content(_content), do: {:error, :invalid_content}

  defp normalize_privacy_class(class) when class in @privacy_classes, do: {:ok, class}

  defp normalize_privacy_class(class) when is_atom(class),
    do: class |> Atom.to_string() |> normalize_privacy_class()

  defp normalize_privacy_class(_class), do: {:error, :invalid_privacy_class}

  defp safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      key = to_string(key)

      if sensitive_key?(key) do
        acc
      else
        Map.put(acc, key, safe_value(value))
      end
    end)
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_value(value) when is_binary(value) do
    value
    |> Redactor.redact()
    |> elem(0)
    |> String.slice(0, 2_000)
  end

  defp safe_value(value) when is_integer(value) or is_float(value) or is_boolean(value), do: value
  defp safe_value(nil), do: nil

  defp safe_value(values) when is_list(values),
    do: values |> Enum.map(&safe_value/1) |> Enum.take(80)

  defp safe_value(%{} = value), do: safe_metadata(value)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 1_000)

  defp sensitive_key?(key) do
    normalized = String.downcase(key)

    normalized in @sensitive_exact_keys or
      String.ends_with?(normalized, "_token") or
      Enum.any?(@sensitive_key_fragments, &String.contains?(normalized, &1))
  end

  defp fetch_attr(attrs, key, default \\ nil) do
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end

  defp positive_integer(value, _default) when is_integer(value) and value > 0, do: value
  defp positive_integer(_value, default), do: default

  defp nonnegative_integer(value, _default) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value, default), do: default
end
