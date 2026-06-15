defmodule AgenticAssistantPlatformVe.AgentMemory.ChangesetHelpers do
  import Ecto.Changeset

  def put_content_hash(changeset, source_field, hash_field \\ :content_hash) do
    case {get_change(changeset, hash_field), get_field(changeset, source_field)} do
      {nil, value} when is_binary(value) and value != "" ->
        put_change(changeset, hash_field, :crypto.hash(:sha256, value))

      _other ->
        changeset
    end
  end

  def validate_binary_hash(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_binary(value), do: [], else: [{field, "must be binary"}]
    end)
  end

  def validate_metadata_map(changeset, fields) do
    Enum.reduce(List.wrap(fields), changeset, fn field, changeset ->
      validate_change(changeset, field, fn ^field, value ->
        if is_map(value), do: [], else: [{field, "must be a map"}]
      end)
    end)
  end

  def validate_integer_list(changeset, fields) do
    Enum.reduce(List.wrap(fields), changeset, fn field, changeset ->
      validate_change(changeset, field, fn ^field, value ->
        if positive_integer_list?(value) do
          []
        else
          [{field, "must be a list of positive integers"}]
        end
      end)
    end)
  end

  def validate_map_list(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if is_list(value) and Enum.all?(value, &is_map/1) do
        []
      else
        [{field, "must be a list of maps"}]
      end
    end)
  end

  def validate_source_range(changeset) do
    start_sequence = get_field(changeset, :source_start_sequence)
    end_sequence = get_field(changeset, :source_end_sequence)

    case {start_sequence, end_sequence} do
      {nil, nil} ->
        changeset

      {start_sequence, end_sequence}
      when is_integer(start_sequence) and is_integer(end_sequence) and start_sequence > 0 and
             end_sequence >= start_sequence ->
        changeset

      _other ->
        changeset
        |> add_error(:source_start_sequence, "must be paired with a valid end sequence")
        |> add_error(:source_end_sequence, "must be greater than or equal to start sequence")
    end
  end

  def validate_source_reference(changeset, opts \\ []) do
    message_fields = Keyword.get(opts, :message_fields, [:source_message_ids])
    event_fields = Keyword.get(opts, :event_fields, [:source_event_ids])
    observation_fields = Keyword.get(opts, :observation_fields, [])

    has_range? =
      is_integer(get_field(changeset, :source_start_sequence)) and
        is_integer(get_field(changeset, :source_end_sequence))

    has_source_ids? =
      Enum.any?(message_fields ++ event_fields ++ observation_fields, fn field ->
        field
        |> then(&get_field(changeset, &1, []))
        |> non_empty_integer_list?()
      end)

    if has_range? or has_source_ids? do
      changeset
    else
      add_error(
        changeset,
        :source_message_ids,
        "must include source sequence range or source ids"
      )
    end
  end

  def validate_retention_policy(changeset) do
    changeset
    |> validate_required([:retention_policy])
    |> validate_length(:retention_policy, min: 3, max: 80)
    |> validate_format(:retention_policy, ~r/^[a-z0-9_:-]+$/)
  end

  defp positive_integer_list?(value) when is_list(value) do
    Enum.all?(value, fn item -> is_integer(item) and item > 0 end)
  end

  defp positive_integer_list?(_value), do: false

  defp non_empty_integer_list?(value), do: positive_integer_list?(value) and value != []
end
