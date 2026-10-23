defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.ChildBinding do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:id, Ecto.UUID, autogenerate: true}
  schema "agent_child_bindings" do
    field :parent_id, Ecto.UUID
    field :child_id, Ecto.UUID
    field :task_digest, :binary
    field :input_digest, :binary
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end
