defmodule AgenticAssistantPlatformVe.Ecommerce.Connection do
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @enforce_keys [:scope, :base_url, :token]
  defstruct [
    :scope,
    :base_url,
    :token,
    receive_timeout: 15_000,
    connect_timeout: 5_000,
    metadata: %{}
  ]

  @type t :: %__MODULE__{
          scope: Scope.t(),
          base_url: String.t(),
          token: String.t(),
          receive_timeout: pos_integer(),
          connect_timeout: pos_integer(),
          metadata: map()
        }

  def new(attrs) when is_map(attrs) or is_list(attrs) do
    attrs = Map.new(attrs)

    with {:ok, scope} <- fetch_scope(attrs),
         {:ok, base_url} <- fetch_required_string(attrs, :base_url),
         {:ok, token} <- fetch_required_string(attrs, :token),
         {:ok, receive_timeout} <- fetch_timeout(attrs, :receive_timeout, 15_000),
         {:ok, connect_timeout} <- fetch_timeout(attrs, :connect_timeout, 5_000),
         {:ok, metadata} <- fetch_metadata(attrs) do
      {:ok,
       %__MODULE__{
         scope: scope,
         base_url: normalize_base_url(base_url),
         token: token,
         receive_timeout: receive_timeout,
         connect_timeout: connect_timeout,
         metadata: metadata
       }}
    end
  end

  def new(_attrs), do: {:error, :invalid_connection}

  def new!(attrs) do
    case new(attrs) do
      {:ok, connection} -> connection
      {:error, reason} -> raise ArgumentError, "invalid e-commerce connection: #{inspect(reason)}"
    end
  end

  defp fetch_scope(attrs) do
    case fetch_attr(attrs, :scope) do
      %Scope{} = scope -> {:ok, scope}
      _other -> {:error, :invalid_scope}
    end
  end

  defp fetch_required_string(attrs, key) do
    case fetch_attr(attrs, key) do
      value when is_binary(value) ->
        value = String.trim(value)

        if value == "" do
          {:error, {:missing, key}}
        else
          {:ok, value}
        end

      _other ->
        {:error, {:missing, key}}
    end
  end

  defp fetch_timeout(attrs, key, default) do
    case fetch_attr(attrs, key, default) do
      timeout when is_integer(timeout) and timeout > 0 -> {:ok, timeout}
      _other -> {:error, {:invalid_timeout, key}}
    end
  end

  defp fetch_metadata(attrs) do
    case fetch_attr(attrs, :metadata, %{}) do
      metadata when is_map(metadata) -> {:ok, metadata}
      _other -> {:error, :invalid_metadata}
    end
  end

  defp fetch_attr(attrs, key, default \\ nil) do
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp normalize_base_url(base_url) do
    base_url
    |> String.trim()
    |> String.trim_trailing("/")
  end
end

defimpl Inspect, for: AgenticAssistantPlatformVe.Ecommerce.Connection do
  import Inspect.Algebra

  def inspect(connection, opts) do
    concat([
      "#AgenticAssistantPlatformVe.Ecommerce.Connection<",
      to_doc(
        [
          tenant_public_id: connection.scope.tenant_public_id,
          base_url: connection.base_url,
          token: "[REDACTED]",
          receive_timeout: connection.receive_timeout,
          connect_timeout: connection.connect_timeout
        ],
        opts
      ),
      ">"
    ])
  end
end
