defmodule AgenticAssistantPlatformVe.LLM.OpenRouterModelValidationRun do
  @moduledoc """
  Safe validation-run audit row for a global OpenRouter model.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel

  @statuses ~w(validating validated validation_failed discarded)

  schema "open_router_model_validation_runs" do
    field :attempt_number, :integer
    field :status, :string
    field :step_summaries, :map, default: %{}
    field :safe_failure_code, :string
    field :safe_failure_message, :string
    field :metadata, :map, default: %{}
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    belongs_to :open_router_model, OpenRouterModel
    belongs_to :chat_session, Session

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :open_router_model_id,
      :chat_session_id,
      :attempt_number,
      :status,
      :step_summaries,
      :safe_failure_code,
      :safe_failure_message,
      :metadata,
      :started_at,
      :completed_at
    ])
    |> validate_required([
      :open_router_model_id,
      :attempt_number,
      :status,
      :step_summaries,
      :metadata,
      :started_at
    ])
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:attempt_number, greater_than: 0)
    |> validate_length(:safe_failure_code, max: 120)
    |> validate_length(:safe_failure_message, max: 500)
    |> validate_map(:step_summaries)
    |> validate_map(:metadata)
    |> validate_completed_after_started()
    |> foreign_key_constraint(:open_router_model_id)
    |> foreign_key_constraint(:chat_session_id)
    |> unique_constraint([:open_router_model_id, :attempt_number],
      name: :open_router_model_validation_runs_model_attempt_index
    )
    |> check_constraint(:status, name: :open_router_model_validation_runs_status_check)
    |> check_constraint(:attempt_number,
      name: :open_router_model_validation_runs_attempt_number_check
    )
  end

  defp validate_completed_after_started(changeset) do
    started_at = get_field(changeset, :started_at)
    completed_at = get_field(changeset, :completed_at)

    if started_at && completed_at && DateTime.compare(completed_at, started_at) == :lt do
      add_error(changeset, :completed_at, "must be after started_at")
    else
      changeset
    end
  end

  defp validate_map(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_map(value), do: [], else: [{field, "must be a map"}]
    end)
  end
end
