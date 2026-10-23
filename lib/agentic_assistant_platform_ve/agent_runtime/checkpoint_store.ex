defmodule AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore.Row do
  @moduledoc false
  use Ecto.Schema

  schema "agent_checkpoints" do
    field :run_id, Ecto.UUID
    field :namespace, :string, default: ""
    field :checkpoint_id, :string
    field :parent_id, :string
    field :envelope_version, :integer, default: 1
    field :profile_version, :integer
    field :payload, :binary, redact: true
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore.Write do
  @moduledoc false
  use Ecto.Schema

  schema "agent_checkpoint_writes" do
    field :run_id, Ecto.UUID
    field :namespace, :string, default: ""
    field :checkpoint_id, :string
    field :task_id, :string
    field :index, :integer
    field :channel, :string
    field :task_path, :string, default: ""
    field :payload, :binary, redact: true
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.CheckpointStore do
  @moduledoc "PostgreSQL saver bound to one trusted run and its current execution fence."
  @behaviour BeamWeaver.Checkpoint.Saver
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, CheckpointCodec, Lease}
  alias __MODULE__.{Row, Write}
  alias BeamWeaver.Checkpoint
  alias BeamWeaver.Checkpoint.PendingWrite

  @derive {Inspect, only: []}
  @enforce_keys [:lease]
  defstruct [:lease]

  def new(%Lease{} = lease), do: %__MODULE__{lease: lease}

  @impl true
  def fetch_tuple(saver, config) do
    checked(saver, fn run, _now ->
      c = config!(saver, config)
      row = find_row(run.id, c)
      if row, do: tuple!(row, run), else: nil
    end)
  end

  @impl true
  def get_tuple(saver, config), do: unwrap!(fetch_tuple(saver, config))

  @impl true
  def list_result(saver, config, opts) do
    checked(saver, fn run, _now ->
      c = if config, do: config!(saver, config), else: %{}
      limit = Keyword.get(opts, :limit, 100)
      unless is_integer(limit) and limit in 0..256, do: Repo.rollback(:checkpoint_limit)
      filter = Keyword.get(opts, :filter, %{})
      read_limit = if map_size(filter) == 0, do: limit, else: 257

      query =
        from(r in Row, where: r.run_id == ^run.id, order_by: [desc: r.id], limit: ^read_limit)

      query =
        if c["checkpoint_ns"],
          do: from(r in query, where: r.namespace == ^c["checkpoint_ns"]),
          else: query

      query =
        case Keyword.get(opts, :before) do
          nil ->
            query

          before ->
            before = config!(saver, before)
            row = find_row(run.id, before) || Repo.rollback(:checkpoint_missing)
            from(r in query, where: r.id < ^row.id)
        end

      rows = Repo.all(query, log: false)

      if length(rows) > 256 or Enum.reduce(rows, 0, &(byte_size(&1.payload) + &2)) > 8_388_608,
        do: Repo.rollback(:checkpoint_limit)

      history_storage_bound!(run.id, rows)

      rows
      |> Enum.map(&tuple!(&1, run))
      |> Enum.filter(fn tuple ->
        Enum.all?(filter, fn {key, value} -> tuple.metadata[to_string(key)] == value end)
      end)
      |> Enum.take(limit)
    end)
  end

  @impl true
  def list(saver, config, opts), do: unwrap!(list_result(saver, config, opts))

  @impl true
  def put(saver, config, checkpoint, metadata, versions) do
    checked(saver, fn run, _now -> put!(saver, run, config, checkpoint, metadata, versions) end)
  end

  defp put!(saver, run, config, checkpoint, metadata, versions) do
    c = config!(saver, config)
    checkpoint = CheckpointCodec.checkpoint!(checkpoint)
    id = checkpoint["id"] || Ecto.UUID.generate()
    valid_string!(id, 256)
    ns = c["checkpoint_ns"]
    existing = find_row(run.id, Map.put(c, "checkpoint_id", id))
    parent = if existing, do: nil, else: find_row(run.id, c)
    lineage = c |> Map.get("checkpoint_map", %{}) |> Map.put(ns, id)

    stored = %{
      "configurable" => %{
        "thread_id" => run.id,
        "checkpoint_ns" => ns,
        "checkpoint_id" => id,
        "checkpoint_map" => lineage
      }
    }

    stored =
      if c["checkpoint_target_ns"],
        do: put_in(stored, ["configurable", "checkpoint_target_ns"], c["checkpoint_target_ns"]),
        else: stored

    parent_config =
      cond do
        existing -> CheckpointCodec.load!(existing.payload).parent_config
        parent && parent.checkpoint_id != id -> CheckpointCodec.load!(parent.payload).config
        true -> nil
      end

    checkpoint =
      checkpoint
      |> Map.put("id", id)
      |> Map.put_new("ts", DateTime.to_iso8601(DateTime.utc_now()))
      |> Map.put_new("channel_versions", versions || %{})

    metadata = Map.new(metadata || %{}, fn {key, value} -> {to_string(key), value} end)

    payload =
      CheckpointCodec.dump!(%{
        config: stored,
        checkpoint: checkpoint,
        metadata: metadata,
        parent_config: parent_config
      })

    if existing do
      Repo.update!(Ecto.Changeset.change(existing, payload: payload), log: false)
    else
      if Repo.aggregate(from(r in Row, where: r.run_id == ^run.id), :count, log: false) >= 4096,
        do: Repo.rollback(:checkpoint_limit)

      Repo.insert!(
        %Row{
          run_id: run.id,
          namespace: ns,
          checkpoint_id: id,
          parent_id: parent && parent.checkpoint_id,
          profile_version: run.profile_version,
          payload: payload
        },
        log: false
      )
    end

    run_storage_bound!(run.id)
    stored
  end

  @impl true
  def put_writes(saver, config, writes, task_id, path) do
    result =
      checked(saver, fn run, _now ->
        c = config!(saver, config)
        unless c["checkpoint_id"], do: Repo.rollback(:checkpoint_missing)
        unless find_row(run.id, c), do: Repo.rollback(:checkpoint_missing)
        valid_string!(task_id, 256)
        valid_string!(path, 2048, true)
        unless is_list(writes) and length(writes) <= 256, do: Repo.rollback(:checkpoint_limit)

        writes
        |> Enum.with_index()
        |> Enum.each(fn {write, index} ->
          {channel, value} =
            case write do
              {channel, value} -> {to_string(channel), value}
              {_task, channel, value} -> {to_string(channel), value}
              _ -> Repo.rollback(:unsafe_checkpoint)
            end

          valid_string!(channel, 256)

          row = %Write{
            run_id: run.id,
            namespace: c["checkpoint_ns"],
            checkpoint_id: c["checkpoint_id"],
            task_id: task_id,
            index: index,
            channel: channel,
            task_path: path,
            payload: CheckpointCodec.dump!(value)
          }

          Repo.insert!(row,
            on_conflict: {:replace, [:channel, :task_path, :payload]},
            conflict_target: [:run_id, :namespace, :checkpoint_id, :task_id, :index],
            log: false
          )
        end)

        write_storage_bound!(run.id, c["checkpoint_ns"], c["checkpoint_id"])
        run_storage_bound!(run.id)
        :ok
      end)

    case result do
      {:ok, :ok} -> :ok
      error -> error
    end
  end

  @impl true
  def get_delta_channel_history(saver, config, channels, opts),
    do: BeamWeaver.Checkpoint.DeltaHistory.get(saver, config, channels, opts)

  # Runtime retention operates through the project context after execution.
  # A graph/config cannot request broad copy or destructive maintenance authority.
  @impl true
  def delete_thread(_saver, _thread), do: {:error, :checkpoint_maintenance_unavailable}
  @impl true
  def delete_for_runs(_saver, _runs), do: {:error, :checkpoint_maintenance_unavailable}
  @impl true
  def copy_thread(_saver, _source, _target), do: {:error, :checkpoint_maintenance_unavailable}
  @impl true
  def prune(_saver, _threads, _opts), do: {:error, :checkpoint_maintenance_unavailable}
  @impl true
  def next_version(_saver, nil, _channel), do: 1
  def next_version(_saver, current, _channel) when is_integer(current), do: current + 1

  defp checked(saver, fun) do
    Admission.with_lease(saver.lease, fun)
  rescue
    _exception -> {:error, :checkpoint_unavailable}
  catch
    :exit, _ -> {:error, :checkpoint_unavailable}
  end

  defp config!(saver, config) do
    c = Checkpoint.configurable(config)
    unless c["thread_id"] == saver.lease.run_id, do: Repo.rollback(:checkpoint_scope_mismatch)
    ns = c["checkpoint_ns"] || ""
    valid_string!(ns, 2048, true)
    if c["checkpoint_id"], do: valid_string!(c["checkpoint_id"], 256)
    lineage = c["checkpoint_map"] || %{}

    unless is_map(lineage) and map_size(lineage) <= 64,
      do: Repo.rollback(:incompatible_checkpoint)

    Enum.each(lineage, fn {namespace, id} ->
      valid_string!(namespace, 2048, true)
      valid_string!(id, 256)
    end)

    if c["checkpoint_target_ns"], do: valid_string!(c["checkpoint_target_ns"], 2048, true)

    Map.take(c, ["thread_id", "checkpoint_id", "checkpoint_map", "checkpoint_target_ns"])
    |> Map.put("checkpoint_ns", ns)
  end

  defp find_row(run_id, c) do
    query =
      from(r in Row,
        where: r.run_id == ^run_id and r.namespace == ^c["checkpoint_ns"],
        order_by: [desc: r.id],
        limit: 1
      )

    query =
      if c["checkpoint_id"],
        do: from(r in query, where: r.checkpoint_id == ^c["checkpoint_id"]),
        else: query

    Repo.one(query, log: false)
  end

  defp tuple!(row, run) do
    unless row.envelope_version == 1 and row.profile_version == run.profile_version and
             run.profile_version == 1,
           do: Repo.rollback(:incompatible_checkpoint)

    tuple = CheckpointCodec.load!(row.payload)
    CheckpointCodec.checkpoint!(tuple.checkpoint)
    writes = writes!(run.id, row.namespace, row.checkpoint_id)
    parent_writes = if row.parent_id, do: writes!(run.id, row.namespace, row.parent_id), else: []

    tuple
    |> Map.put(:pending_write_records, writes)
    |> Map.put(:pending_writes, Enum.map(writes, &PendingWrite.tuple/1))
    |> Map.put(:pending_write_paths, Enum.map(writes, &PendingWrite.path_tuple/1))
    |> Map.put(:parent_pending_writes, Enum.map(parent_writes, &PendingWrite.tuple/1))
  end

  defp writes!(run_id, ns, checkpoint_id) do
    write_storage_bound!(run_id, ns, checkpoint_id)

    Repo.all(
      from(w in Write,
        where: w.run_id == ^run_id and w.namespace == ^ns and w.checkpoint_id == ^checkpoint_id,
        order_by: [asc: w.task_id, asc: w.index]
      ),
      log: false
    )
    |> Enum.map(fn row ->
      %PendingWrite{
        thread_id: run_id,
        checkpoint_ns: ns,
        checkpoint_id: checkpoint_id,
        task_id: row.task_id,
        index: row.index,
        channel: row.channel,
        path: row.task_path,
        value: CheckpointCodec.load!(row.payload)
      }
    end)
  end

  defp write_storage_bound!(run_id, ns, checkpoint_id) do
    {count, bytes} =
      Repo.one(
        from(w in Write,
          where: w.run_id == ^run_id and w.namespace == ^ns and w.checkpoint_id == ^checkpoint_id,
          select: {count(w.id), coalesce(sum(fragment("octet_length(?)", w.payload)), 0)}
        ),
        log: false
      )

    if count > 512 or bytes > 8_388_608, do: Repo.rollback(:checkpoint_limit)
  end

  defp run_storage_bound!(run_id) do
    {count, write_bytes} =
      Repo.one(
        from(w in Write,
          where: w.run_id == ^run_id,
          select: {count(w.id), coalesce(sum(fragment("octet_length(?)", w.payload)), 0)}
        ),
        log: false
      )

    bytes =
      Repo.one(
        from(r in Row,
          where: r.run_id == ^run_id,
          select: coalesce(sum(fragment("octet_length(?)", r.payload)), 0)
        ),
        log: false
      )

    if count > 4096 or write_bytes + bytes > 33_554_432, do: Repo.rollback(:checkpoint_limit)
  end

  defp history_storage_bound!(run_id, rows) do
    sizes =
      Repo.all(
        from(w in Write,
          where: w.run_id == ^run_id,
          group_by: [w.namespace, w.checkpoint_id],
          select: {w.namespace, w.checkpoint_id, sum(fragment("octet_length(?)", w.payload))}
        ),
        log: false
      )
      |> Map.new(fn {ns, id, size} -> {{ns, id}, size} end)

    bytes =
      Enum.reduce(rows, 0, fn row, acc ->
        acc + byte_size(row.payload) + Map.get(sizes, {row.namespace, row.checkpoint_id}, 0) +
          Map.get(sizes, {row.namespace, row.parent_id}, 0)
      end)

    if bytes > 8_388_608, do: Repo.rollback(:checkpoint_limit)
  end

  defp valid_string!(value, max, empty? \\ false) do
    unless is_binary(value) and String.valid?(value) and byte_size(value) <= max and
             (empty? or byte_size(value) > 0),
           do: Repo.rollback(:incompatible_checkpoint)
  end

  defp unwrap!({:ok, value}), do: value
  defp unwrap!({:error, _}), do: raise("agent checkpoint unavailable")
end
