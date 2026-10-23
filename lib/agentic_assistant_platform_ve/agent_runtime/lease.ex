defmodule AgenticAssistantPlatformVe.AgentRuntime.Lease do
  @moduledoc "Server-created execution reference. Never place it in browser or job payloads."
  @derive {Inspect, only: [:run_id, :fence]}
  @enforce_keys [:scope, :run_id, :root_id, :fence, :token, :root_fence]
  defstruct [:scope, :run_id, :root_id, :fence, :token, :root_fence]

  @type t :: %__MODULE__{
          scope: {atom(), pos_integer()},
          run_id: String.t(),
          root_id: String.t(),
          fence: non_neg_integer(),
          token: String.t(),
          root_fence: non_neg_integer()
        }
end
