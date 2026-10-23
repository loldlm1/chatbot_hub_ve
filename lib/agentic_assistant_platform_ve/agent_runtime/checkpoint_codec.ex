defmodule AgenticAssistantPlatformVe.AgentRuntime.CheckpointCodec do
  @moduledoc false
  alias BeamWeaver.Serialization
  alias BeamWeaver.Serialization.Registry

  @forbidden ~w(authorization api_key access_token refresh_token encrypted_credentials credentials
    client_secret code_verifier reasoning reasoning_content chain_of_thought)
  @checkpoint_keys ~w(v id ts channel_values channel_deltas channel_versions versions_seen
    updated_channels next next_tasks tasks interrupts step_start pending_sends checkpoint_map checkpoint_target_ns)
  @scalar_tags ~w(map tuple binary datetime naive_datetime date time atom)
  @excluded [
    BeamWeaver.Core.ContentBlock.Reasoning,
    BeamWeaver.Tracing.Run,
    BeamWeaver.Core.ContentBlock.Image,
    BeamWeaver.Core.ContentBlock.Audio,
    BeamWeaver.Core.ContentBlock.File,
    BeamWeaver.Core.ContentBlock.Video,
    BeamWeaver.Core.ContentBlock.Unknown,
    BeamWeaver.Filesystem.FileData
  ]

  def checkpoint!(checkpoint) when is_map(checkpoint) do
    unless checkpoint["v"] == 1 and Enum.all?(Map.keys(checkpoint), &(&1 in @checkpoint_keys)),
      do: fail!(:incompatible_checkpoint)

    unless is_map(checkpoint["channel_values"]) and is_map(checkpoint["channel_versions"]) and
             is_map(checkpoint["versions_seen"]),
           do: fail!(:incompatible_checkpoint)

    checkpoint
  end

  def checkpoint!(_), do: fail!(:incompatible_checkpoint)

  def dump!(value) do
    validate!(value, 0)

    case Serialization.dump(value, registry: registry()) do
      {:ok, binary} when byte_size(binary) <= 1_048_576 -> binary
      _ -> fail!(:unsafe_checkpoint)
    end
  end

  def load!(binary) when is_binary(binary) and byte_size(binary) <= 1_048_576 do
    # Validate tags before the upstream decoder can degrade an unknown type or log it.
    with {:ok, json} <- Jason.decode(binary) do
      validate_encoded!(json, 0)

      case Serialization.load(binary, registry: registry()) do
        {:ok, value} ->
          validate!(value, 0)
          value

        _ ->
          fail!(:incompatible_checkpoint)
      end
    else
      _ -> fail!(:incompatible_checkpoint)
    end
  end

  def load!(_), do: fail!(:incompatible_checkpoint)

  defp registry do
    original = Registry.new()

    %{original | types: Map.reject(original.types, fn {_tag, module} -> module in @excluded end)}
    |> Registry.register("project.decimal.v1", Decimal)
  end

  defp validate!(_value, depth) when depth > 64, do: fail!(:unsafe_checkpoint)

  defp validate!(%module{} = value, depth) do
    unless Registry.tag_for(registry(), module) || module in [DateTime, NaiveDateTime, Date, Time],
      do: fail!(:unsafe_checkpoint)

    validate!(Map.from_struct(value), depth + 1)
  end

  defp validate!(value, depth) when is_map(value) and map_size(value) <= 4096 do
    Enum.each(value, fn {key, nested} ->
      if (is_binary(key) or is_atom(key)) and String.downcase(to_string(key)) in @forbidden,
        do: fail!(:unsafe_checkpoint)

      validate!(key, depth + 1)
      validate!(nested, depth + 1)
    end)
  end

  defp validate!(value, depth) when is_list(value) and length(value) <= 20_000,
    do: Enum.each(value, &validate!(&1, depth + 1))

  defp validate!(value, depth) when is_tuple(value),
    do: value |> Tuple.to_list() |> validate!(depth + 1)

  defp validate!(value, _) when is_binary(value) and byte_size(value) <= 1_048_576, do: :ok
  defp validate!(value, _) when is_atom(value) or is_number(value), do: :ok
  defp validate!(_, _), do: fail!(:unsafe_checkpoint)

  defp validate_encoded!(_, depth) when depth > 128, do: fail!(:incompatible_checkpoint)

  defp validate_encoded!(value, depth) when is_map(value) do
    if tag = value["__beam_weaver_type__"] do
      unless tag in @scalar_tags or Registry.module_for(registry(), tag),
        do: fail!(:incompatible_checkpoint)

      if tag == "atom" do
        try do
          _ = String.to_existing_atom(value["value"])
        rescue
          _ -> fail!(:incompatible_checkpoint)
        end
      end
    end

    Enum.each(value, fn {_, nested} -> validate_encoded!(nested, depth + 1) end)
  end

  defp validate_encoded!(value, depth) when is_list(value),
    do: Enum.each(value, &validate_encoded!(&1, depth + 1))

  defp validate_encoded!(_, _), do: :ok
  defp fail!(reason), do: AgenticAssistantPlatformVe.Repo.rollback(reason)
end
