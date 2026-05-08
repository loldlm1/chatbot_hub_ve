defmodule ChatbotHubVe.RAG.Query do
  alias ChatbotHubVe.Chat.Redactor
  alias ChatbotHubVe.Tenants.Scope

  @enforce_keys [:tenant_scope, :text_redacted, :query_hash, :top_k]
  defstruct [:tenant_scope, :text_redacted, :query_hash, :top_k, metadata: %{}]

  @type t :: %__MODULE__{
          tenant_scope: Scope.t(),
          text_redacted: String.t(),
          query_hash: binary(),
          top_k: pos_integer(),
          metadata: map()
        }

  def new(scope, text, opts \\ [])

  def new(%Scope{} = scope, text, opts) when is_binary(text) do
    text = String.trim(text)
    {text_redacted, redaction_metadata} = Redactor.redact(text)
    top_k = normalize_top_k(Keyword.get(opts, :top_k, default_top_k()))

    {:ok,
     %__MODULE__{
       tenant_scope: scope,
       text_redacted: text_redacted,
       query_hash: :crypto.hash(:sha256, text_redacted),
       top_k: top_k,
       metadata: %{"redaction" => redaction_metadata}
     }}
  end

  def new(%Scope{}, _text, _opts), do: {:error, :invalid_query}

  def searchable?(%__MODULE__{text_redacted: text}) do
    text
    |> String.replace(~r/[^\p{L}\p{N}]+/u, "")
    |> String.length()
    |> Kernel.>=(2)
  end

  defp normalize_top_k(value) when is_integer(value), do: value |> max(1) |> min(5)
  defp normalize_top_k(_value), do: default_top_k()

  defp default_top_k do
    :chatbot_hub_ve
    |> Application.get_env(:rag, [])
    |> Keyword.get(:top_k, 5)
  end
end
