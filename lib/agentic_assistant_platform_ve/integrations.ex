defmodule AgenticAssistantPlatformVe.Integrations do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.ApiKeys.ApiKey
  alias AgenticAssistantPlatformVe.Ecommerce
  alias AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting
  alias AgenticAssistantPlatformVe.Integrations.Event
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Usage

  @public_id_collision_attempts 3

  def accept_event(%Scope{} = scope, %ApiKey{} = api_key, attrs) when is_map(attrs) do
    attrs = normalize_attrs(attrs)

    with :ok <- ensure_api_key_scope(scope, api_key),
         {:ok, idempotency_key} <- fetch_required(attrs, "idempotency_key") do
      case get_event_by_idempotency_key(scope, idempotency_key) do
        %Event{} = event ->
          {:ok, %{event: event, duplicate?: true}}

        nil ->
          create_event(scope, api_key, attrs, @public_id_collision_attempts)
      end
    end
  end

  def get_event(%Scope{} = scope, id) when is_integer(id) do
    Repo.get_by(Event, id: id, tenant_id: scope.tenant_id)
  end

  def get_event(%Scope{} = scope, id) when is_binary(id) do
    Repo.get_by(Event, id: id, tenant_id: scope.tenant_id)
  end

  def get_event_by_public_id(%Scope{} = scope, public_id) when is_binary(public_id) do
    Repo.get_by(Event, public_id: public_id, tenant_id: scope.tenant_id)
  end

  def list_recent_events(%Scope{} = scope, opts \\ []) do
    Event
    |> where([event], event.tenant_id == ^scope.tenant_id)
    |> order_by([event], desc: event.received_at, desc: event.id)
    |> limit(^Keyword.get(opts, :limit, 10))
    |> Repo.all()
  end

  def count_events_by_status(%Scope{} = scope) do
    Event
    |> where([event], event.tenant_id == ^scope.tenant_id)
    |> group_by([event], event.status)
    |> select([event], {event.status, count(event.id)})
    |> Repo.all()
    |> Map.new(fn {status, count} -> {status, count} end)
  end

  def prune_before(cutoff, opts \\ []) do
    query =
      Event
      |> where([event], event.received_at < ^cutoff)
      |> maybe_scope_tenant(opts)

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  def mark_processing(%Scope{} = scope, %Event{} = event) do
    update_status(scope, event, %{status: "processing", error_code: nil, error_message: nil})
  end

  def mark_processed(%Scope{} = scope, %Event{} = event, metadata \\ %{}) do
    update_status(scope, event, %{
      status: "processed",
      processed_at: utc_now(),
      error_code: nil,
      error_message: nil,
      metadata: merge_metadata(event, metadata)
    })
    |> tap_usage(scope)
  end

  def mark_ignored(%Scope{} = scope, %Event{} = event, reason, metadata \\ %{}) do
    update_status(scope, event, %{
      status: "ignored",
      processed_at: utc_now(),
      error_code: to_string(reason),
      error_message: safe_error_message(reason),
      metadata: merge_metadata(event, metadata)
    })
    |> tap_usage(scope)
  end

  def mark_failed(%Scope{} = scope, %Event{} = event, reason) do
    update_status(scope, event, %{
      status: "failed",
      error_code: safe_error_code(reason),
      error_message: safe_error_message(reason)
    })
    |> tap_usage(scope)
  end

  defp create_event(_scope, _api_key, _attrs, 0), do: {:error, :public_id_collision}

  defp create_event(%Scope{} = scope, %ApiKey{} = api_key, attrs, attempts) do
    with {:ok, setting} <- resolve_connection(scope, attrs) do
      %Event{
        tenant_id: scope.tenant_id,
        api_key_id: api_key.id,
        connection_setting_id: setting.id
      }
      |> Event.create_changeset(event_attrs(attrs))
      |> Repo.insert()
      |> case do
        {:ok, event} ->
          {:ok, %{event: event, duplicate?: false}}

        {:error, changeset} = error ->
          cond do
            unique_error?(changeset, :public_id) and attempts > 1 ->
              create_event(scope, api_key, attrs, attempts - 1)

            unique_error?(changeset, :idempotency_key) ->
              case get_event_by_idempotency_key(scope, attrs["idempotency_key"]) do
                %Event{} = event -> {:ok, %{event: event, duplicate?: true}}
                nil -> error
              end

            true ->
              error
          end
      end
    end
  end

  defp event_attrs(attrs) do
    %{
      event_type: attrs["event_type"],
      idempotency_key: attrs["idempotency_key"],
      source: attrs["source"],
      source_store_id: attrs["source_store_id"],
      external_id: attrs["external_id"],
      sku: attrs["sku"],
      status: "accepted",
      occurred_at: attrs["occurred_at"],
      received_at: utc_now(),
      metadata: safe_metadata(attrs["metadata"])
    }
  end

  defp resolve_connection(%Scope{} = scope, attrs) do
    with {:ok, source} <- fetch_required(attrs, "source"),
         {:ok, source_store_id} <- fetch_required(attrs, "source_store_id"),
         {:ok, %ConnectionSetting{} = setting} <-
           Ecommerce.resolve_connection_setting_by_source_store(scope, source, source_store_id) do
      {:ok, setting}
    else
      {:error, reason}
      when reason in [
             :missing_source,
             :unsupported_source,
             :missing_source_store_id,
             :connection_not_found,
             :ambiguous_connection
           ] ->
        {:error, reason}
    end
  end

  defp update_status(%Scope{} = scope, %Event{} = event, attrs) do
    with :ok <- ensure_event_scope(scope, event),
         %Event{} = event <- get_event(scope, event.id) do
      event
      |> Event.status_changeset(attrs)
      |> Repo.update()
    else
      nil -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp get_event_by_idempotency_key(%Scope{} = scope, idempotency_key) do
    Repo.get_by(Event, tenant_id: scope.tenant_id, idempotency_key: idempotency_key)
  end

  defp ensure_api_key_scope(%Scope{} = scope, %ApiKey{} = api_key) do
    cond do
      api_key.tenant_id != scope.tenant_id -> {:error, :invalid_token}
      api_key.token_type != "integration" -> {:error, :wrong_type}
      true -> :ok
    end
  end

  defp ensure_event_scope(%Scope{} = scope, %Event{} = event) do
    if event.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp maybe_scope_tenant(query, opts) do
    case Keyword.get(opts, :tenant_id) do
      id when is_integer(id) -> where(query, [event], event.tenant_id == ^id)
      _other -> query
    end
  end

  defp normalize_attrs(attrs) do
    attrs
    |> Map.new(fn {key, value} -> {to_string(key), value} end)
    |> normalize_source_alias()
    |> normalize_datetime("occurred_at")
  end

  defp normalize_source_alias(attrs) do
    source = attrs["source"] || attrs["provider"]
    Map.put(attrs, "source", source)
  end

  defp normalize_datetime(attrs, key) do
    case Map.get(attrs, key) do
      %DateTime{} = datetime ->
        Map.put(attrs, key, DateTime.truncate(datetime, :second))

      value when is_binary(value) ->
        case DateTime.from_iso8601(value) do
          {:ok, datetime, _offset} -> Map.put(attrs, key, DateTime.truncate(datetime, :second))
          {:error, _reason} -> attrs
        end

      _other ->
        attrs
    end
  end

  defp fetch_required(attrs, key) do
    case Map.get(attrs, key) do
      value when is_binary(value) ->
        value = String.trim(value)
        if value == "", do: {:error, missing_reason(key)}, else: {:ok, value}

      _other ->
        {:error, missing_reason(key)}
    end
  end

  defp missing_reason("idempotency_key"), do: :missing_idempotency_key
  defp missing_reason("source"), do: :missing_source
  defp missing_reason("source_store_id"), do: :missing_source_store_id
  defp missing_reason(_key), do: :missing_field

  defp safe_metadata(metadata) when is_map(metadata), do: metadata
  defp safe_metadata(_metadata), do: %{}

  defp merge_metadata(%Event{} = event, metadata) when is_map(metadata) do
    Map.merge(event.metadata || %{}, stringify_metadata(metadata))
  end

  defp merge_metadata(%Event{} = event, _metadata), do: event.metadata || %{}

  defp stringify_metadata(metadata) do
    Map.new(metadata, fn {key, value} -> {to_string(key), value} end)
  end

  defp unique_error?(changeset, field), do: Keyword.has_key?(changeset.errors, field)

  defp safe_error_code(reason) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_code({reason, _message}) when is_atom(reason), do: Atom.to_string(reason)
  defp safe_error_code(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp safe_error_code(%Ecto.Changeset{}), do: "invalid_changeset"
  defp safe_error_code(_reason), do: "processing_failed"

  defp safe_error_message(reason) when is_atom(reason), do: Atom.to_string(reason)

  defp safe_error_message({reason, message}) when is_atom(reason) and is_binary(message),
    do: message

  defp safe_error_message(%{message: message}) when is_binary(message), do: message
  defp safe_error_message(%Ecto.Changeset{}), do: "event could not be processed"

  defp safe_error_message(reason) when is_binary(reason) do
    reason
    |> String.replace(~r/(aapv_(?:wgt|int|adm)_[A-Za-z0-9_-]+)/, "[REDACTED_TOKEN]")
    |> String.replace(~r/(Bearer\s+)[A-Za-z0-9._~+\/=-]+/i, "\\1[REDACTED]")
    |> String.slice(0, 500)
  end

  defp safe_error_message(_reason), do: "event could not be processed"

  defp tap_usage({:ok, %Event{} = event} = result, %Scope{} = scope) do
    _ignored = Usage.record_integration_event(scope, event)
    result
  end

  defp tap_usage(result, _scope), do: result

  defp utc_now, do: DateTime.utc_now(:second)
end
