defmodule AgenticAssistantPlatformVe.RAG.Grounding do
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.RAG.Context
  alias AgenticAssistantPlatformVe.RAG.LiveFacts
  alias AgenticAssistantPlatformVe.RAG.Retriever
  alias AgenticAssistantPlatformVe.RAG.Traces
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def build(scope, session, user_message, opts \\ [])

  def build(%Scope{} = scope, %Session{} = session, %Message{} = user_message, opts) do
    with {:ok, context} <-
           Retriever.retrieve_products(scope, user_message.content_redacted, opts),
         {:ok, context} <- maybe_enrich_live_facts(scope, context, opts),
         {:ok, trace} <- Traces.create(scope, session, user_message, context) do
      {:ok, Context.with_trace(context, trace.public_id), trace}
    end
  end

  def build(
        %RuntimeScope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        opts
      ) do
    with {:ok, context} <-
           Retriever.retrieve_products(scope, user_message.content_redacted, opts),
         {:ok, context} <- maybe_enrich_live_facts(scope, context, opts),
         {:ok, trace} <- Traces.create(scope, session, user_message, context) do
      {:ok, Context.with_trace(context, trace.public_id), trace}
    end
  end

  defp maybe_enrich_live_facts(%Scope{} = scope, %Context{} = context, opts) do
    case Keyword.get(opts, :live_facts) do
      %{setting: setting, token: token} -> LiveFacts.enrich(scope, context, setting, token, opts)
      [setting: setting, token: token] -> LiveFacts.enrich(scope, context, setting, token, opts)
      %{setting: setting} -> LiveFacts.enrich(scope, context, setting, opts)
      [setting: setting] -> LiveFacts.enrich(scope, context, setting, opts)
      _other -> {:ok, context}
    end
  end

  defp maybe_enrich_live_facts(%RuntimeScope{scope_type: "organization"} = scope, context, opts) do
    if Keyword.get(opts, :live_facts_enabled, false) or Keyword.get(opts, :live_facts) == true do
      LiveFacts.enrich(scope, context, opts)
    else
      {:ok, context}
    end
  end

  defp maybe_enrich_live_facts(%RuntimeScope{}, %Context{} = context, _opts), do: {:ok, context}
end
