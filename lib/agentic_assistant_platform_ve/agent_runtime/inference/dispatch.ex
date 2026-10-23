defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch do
  @moduledoc "Content-free record of one actual provider attempt; not a usage estimate."
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: false}
  schema "agent_provider_dispatches" do
    field :run_id, Ecto.UUID
    field :root_id, Ecto.UUID
    field :invocation_id, Ecto.UUID
    field :attempt, :integer
    field :fence, :integer
    field :permit_digest, :binary, redact: true
    field :provider, :string
    field :connection_id, :integer
    field :auth_version, :integer
    field :selection_digest, :binary
    field :account_digest, :binary, redact: true
    field :model, :string
    field :reasoning, :string
    field :lane, :string
    field :background, :boolean, default: false
    field :status, :string, default: "prepared"
    field :permit_until, :utc_datetime_usec
    field :generation_id, :string, redact: true
    field :outcome, :string
    field :request_digest, :binary, redact: true
    field :sent_at, :utc_datetime_usec
    field :finished_at, :utc_datetime_usec
    field :input_tokens, :integer
    field :output_tokens, :integer
    field :usage_source, :string, default: "missing"
    field :latency_ms, :integer
    timestamps(type: :utc_datetime_usec)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Dispatch.Permit do
  @moduledoc false
  @derive {Inspect, only: [:id, :provider]}
  defstruct [
    :id,
    :token,
    :invocation_id,
    :provider,
    :model,
    :reasoning,
    :auth,
    :connection_id,
    :auth_version,
    :selection_digest,
    :quote,
    :input_tokens,
    :max_tokens
  ]
end
