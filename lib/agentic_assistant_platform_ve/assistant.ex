defmodule AgenticAssistantPlatformVe.Assistant do
  @moduledoc "The single tenant assistant entrypoint; BeamWeaver owns its read-only tool loop."
  defdelegate run(scope, snapshot, opts \\ []), to: AgenticAssistantPlatformVe.Assistant.Engine
end
