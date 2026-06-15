defmodule AgenticAssistantPlatformVe.Audit do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Accounts.User
  alias AgenticAssistantPlatformVe.Audit.Event
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Tenants.Tenant

  @sensitive_fragments ~w(
    api apikey authorization bearer content credential digest key message password
    prompt provider_request provider_response raw secret session token transcript
  )

  def list_events(opts \\ []) do
    Event
    |> filter_events(opts)
    |> order_by([event], desc: event.inserted_at, desc: event.id)
    |> limit(^Keyword.get(opts, :limit, 100))
    |> preload([:accounts_user, :tenant])
    |> Repo.all()
  end

  def create_event(attrs) when is_map(attrs) do
    attrs =
      attrs
      |> Map.new(fn {key, value} -> {normalize_event_key(key), value} end)
      |> Map.update(:metadata, %{}, &safe_metadata/1)

    %Event{}
    |> Event.changeset(attrs)
    |> Repo.insert()
  end

  def record(%User{} = user, action, opts \\ []) do
    create_event(%{
      accounts_user_id: user.id,
      tenant_id: tenant_id(opts[:tenant_id] || opts[:tenant] || opts[:tenant_scope]),
      action: action,
      target_type: opts[:target_type],
      target_id: target_id(opts[:target_id]),
      metadata: safe_metadata(opts[:metadata] || %{}),
      ip: opts[:ip],
      user_agent: opts[:user_agent]
    })
  end

  def safe_metadata(metadata) when is_map(metadata) do
    metadata
    |> Enum.reject(fn {key, _value} -> sensitive_key?(key) end)
    |> Map.new(fn {key, value} -> {to_string(key), safe_value(value)} end)
  end

  def safe_metadata(_metadata), do: %{}

  defp filter_events(query, opts) do
    Enum.reduce(opts, query, fn
      {:tenant_id, tenant_id}, query ->
        where(query, [event], event.tenant_id == ^tenant_id)

      {:accounts_user_id, user_id}, query ->
        where(query, [event], event.accounts_user_id == ^user_id)

      {:action, action}, query ->
        where(query, [event], event.action == ^action)

      {:target_type, target_type}, query ->
        where(query, [event], event.target_type == ^target_type)

      {_key, _value}, query ->
        query
    end)
  end

  defp sensitive_key?(key) do
    normalized = key |> to_string() |> String.downcase()
    Enum.any?(@sensitive_fragments, &String.contains?(normalized, &1))
  end

  defp safe_value(value) when is_binary(value), do: String.slice(value, 0, 500)
  defp safe_value(value) when is_integer(value) or is_boolean(value) or is_nil(value), do: value
  defp safe_value(value) when is_float(value), do: value
  defp safe_value(%Decimal{} = value), do: Decimal.to_string(value)
  defp safe_value(%DateTime{} = value), do: DateTime.to_iso8601(value)
  defp safe_value(%NaiveDateTime{} = value), do: NaiveDateTime.to_iso8601(value)
  defp safe_value(value) when is_map(value), do: safe_metadata(value)
  defp safe_value(value) when is_list(value), do: Enum.map(value, &safe_value/1)
  defp safe_value(value), do: value |> inspect() |> String.slice(0, 500)

  defp tenant_id(%Scope{tenant_id: tenant_id}), do: tenant_id
  defp tenant_id(%Tenant{id: tenant_id}), do: tenant_id
  defp tenant_id(tenant_id) when is_integer(tenant_id), do: tenant_id
  defp tenant_id(_tenant), do: nil

  defp target_id(nil), do: nil
  defp target_id(target_id), do: target_id |> to_string() |> String.slice(0, 120)

  defp normalize_event_key("accounts_user_id"), do: :accounts_user_id
  defp normalize_event_key("tenant_id"), do: :tenant_id
  defp normalize_event_key("action"), do: :action
  defp normalize_event_key("target_type"), do: :target_type
  defp normalize_event_key("target_id"), do: :target_id
  defp normalize_event_key("metadata"), do: :metadata
  defp normalize_event_key("ip"), do: :ip
  defp normalize_event_key("user_agent"), do: :user_agent
  defp normalize_event_key(key), do: key
end
