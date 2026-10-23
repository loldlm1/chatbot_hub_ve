defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Message do
  @roles ~w(system user assistant tool)

  @enforce_keys [:role, :content]
  defstruct [:role, :content, metadata: %{}]

  @type t :: %__MODULE__{role: String.t(), content: String.t(), metadata: map()}

  def roles, do: @roles

  def new(role, content, metadata \\ %{}) do
    with {:ok, role} <- normalize_role(role),
         {:ok, metadata} <- normalize_metadata(metadata) do
      with {:ok, content} <- normalize_content(role, content, metadata) do
        {:ok, %__MODULE__{role: role, content: content, metadata: metadata}}
      end
    end
  end

  def new!(role, content, metadata \\ %{}) do
    case new(role, content, metadata) do
      {:ok, message} -> message
      {:error, reason} -> raise ArgumentError, "invalid LLM message: #{inspect(reason)}"
    end
  end

  defp normalize_role(role) when is_atom(role), do: role |> Atom.to_string() |> normalize_role()

  defp normalize_role(role) when role in @roles, do: {:ok, role}
  defp normalize_role(_role), do: {:error, :invalid_role}

  defp normalize_content(role, content, metadata) when is_binary(content) do
    content = String.trim(content)

    if content == "" and not assistant_tool_call?(role, metadata) do
      {:error, :empty_content}
    else
      {:ok, content}
    end
  end

  defp normalize_content(_role, _content, _metadata), do: {:error, :invalid_content}

  defp normalize_metadata(metadata) when is_map(metadata) do
    {:ok, Map.new(metadata, fn {key, value} -> {to_string(key), value} end)}
  end

  defp normalize_metadata(_metadata), do: {:error, :invalid_metadata}

  defp assistant_tool_call?("assistant", %{"tool_calls" => tool_calls}) when is_list(tool_calls),
    do: tool_calls != []

  defp assistant_tool_call?(_role, _metadata), do: false
end
