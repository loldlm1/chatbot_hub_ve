defmodule AgenticAssistantPlatformVe.RAG.Query do
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.RAG.RetrievalScope
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @enforce_keys [:retrieval_scope, :text_redacted, :query_hash, :top_k]
  defstruct [
    :tenant_scope,
    :retrieval_scope,
    :text_redacted,
    :query_hash,
    :top_k,
    allowed_tenant_ids: [],
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          tenant_scope: Scope.t() | nil,
          retrieval_scope: RetrievalScope.t(),
          text_redacted: String.t(),
          query_hash: binary(),
          top_k: pos_integer(),
          allowed_tenant_ids: [integer()],
          metadata: map()
        }

  def new(scope, text, opts \\ [])

  def new(%Scope{} = scope, text, opts) when is_binary(text) do
    scope
    |> RetrievalScope.from_tenant_scope()
    |> build(text, opts)
  end

  def new(%RuntimeScope{} = scope, text, opts) when is_binary(text) do
    scope
    |> RetrievalScope.from_runtime_scope()
    |> build(text, opts)
  end

  def new(%RetrievalScope{} = scope, text, opts) when is_binary(text) do
    build(scope, text, opts)
  end

  def new(%Scope{}, _text, _opts), do: {:error, :invalid_query}
  def new(%RuntimeScope{}, _text, _opts), do: {:error, :invalid_query}
  def new(%RetrievalScope{}, _text, _opts), do: {:error, :invalid_query}

  def searchable?(%__MODULE__{text_redacted: text}) do
    text
    |> String.replace(~r/[^\p{L}\p{N}]+/u, "")
    |> String.length()
    |> Kernel.>=(2)
  end

  defp build(%RetrievalScope{} = retrieval_scope, text, opts) do
    text = String.trim(text)
    {text_redacted, redaction_metadata} = Redactor.redact(text)
    top_k = normalize_top_k(Keyword.get(opts, :top_k, default_top_k()))

    {:ok,
     %__MODULE__{
       tenant_scope: retrieval_scope.tenant_scope,
       retrieval_scope: retrieval_scope,
       text_redacted: text_redacted,
       query_hash: :crypto.hash(:sha256, text_redacted),
       top_k: top_k,
       allowed_tenant_ids: retrieval_scope.allowed_tenant_ids,
       metadata: %{
         "redaction" => redaction_metadata,
         "retrieval_scope" => RetrievalScope.safe_metadata(retrieval_scope)
       }
     }}
  end

  defp normalize_top_k(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_top_k(_value), do: default_top_k()

  defp default_top_k do
    :agentic_assistant_platform_ve
    |> Application.get_env(:rag, [])
    |> Keyword.get(:top_k, 5)
  end
end
