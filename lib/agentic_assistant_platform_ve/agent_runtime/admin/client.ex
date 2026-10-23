defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Client do
  @moduledoc "Private bounded native Spree transport; paths are selected by application code."
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.Integration

  @doc "Performs one fixed native operation with server-owned credentials and options."
  @callback request(
              Integration.t(),
              atom(),
              String.t() | {String.t(), String.t()} | nil,
              map() | list(),
              String.t() | nil,
              keyword()
            ) ::
              {:ok, map()} | {:error, atom()}

  @doc "Dispatches a bounded native operation through the configured server transport."
  def request(integration, operation, id, body, bearer \\ nil, opts \\ []) do
    module =
      Application.get_env(
        :agentic_assistant_platform_ve,
        :admin_assistant_client,
        __MODULE__.HTTP
      )

    module.request(integration, operation, id, body, bearer, opts)
  end
end
