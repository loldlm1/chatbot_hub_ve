defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Client.HTTP do
  @moduledoc false
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Admin.Client
  @base "/api/v3/admin/store-ve/admin-assistant/delegations"
  @limit 262_144

  @impl true
  def request(integration, operation, id, body, bearer, opts) do
    with {:ok, path} <- path(operation, id),
         true <-
           AgenticAssistantPlatformVe.AgentRuntime.Admin.Integrations.origin?(integration.issuer),
         true <- byte_size(encoded_body(operation, body)) <= 65_536 do
      headers = [{"x-assistant-integration-token", integration.encrypted_token}]
      headers = if bearer, do: [{"authorization", "Bearer " <> bearer} | headers], else: headers

      headers =
        if operation == :mcp, do: [{"x-assistant-delegation-id", id} | headers], else: headers

      headers =
        case Keyword.get(opts, :operation_id) do
          nil -> headers
          value -> [{"x-assistant-operation-id", value} | headers]
        end

      connect = [timeout: 5_000]

      connect =
        case Application.get_env(:agentic_assistant_platform_ve, :admin_assistant_cacertfile) do
          nil -> connect
          file -> Keyword.put(connect, :transport_opts, cacertfile: file)
        end

      options = [
        method: :post,
        url: integration.issuer <> path,
        headers: headers,
        retry: false,
        redirect: false,
        raw: true,
        compressed: false,
        receive_timeout: 15_000,
        connect_options: connect,
        into: &bounded/2
      ]

      options =
        if operation == :token,
          do: Keyword.put(options, :form, body),
          else: Keyword.put(options, :json, body)

      options =
        case Keyword.fetch(opts, :plug) do
          {:ok, plug} -> Keyword.put(options, :plug, plug)
          :error -> options
        end

      case Req.request(options) do
        {:ok, %{status: status, body: response, private: private}} when status in 200..299 ->
          if private[:admin_body_overflow],
            do: {:error, :admin_response_too_large},
            else: decode(response)

        {:ok, %{status: status}} when status in [401, 403] ->
          {:error, :admin_authorization_required}

        {:ok, _} ->
          {:error, :admin_request_refused}

        {:error, _} ->
          {:error, :admin_transport_unavailable}
      end
    else
      _ -> {:error, :invalid_admin_request}
    end
  rescue
    _ -> {:error, :admin_transport_unavailable}
  end

  defp path(:redeem, _), do: {:ok, @base <> "/redeem"}
  defp path(:token, _), do: {:ok, "/oauth/token"}

  defp path(:mcp, id) when is_binary(id) do
    if uuid?(id), do: {:ok, "/api/v3/admin/mcp"}, else: {:error, :invalid_id}
  end

  defp path(operation, id) when operation in [:authorization, :preview] do
    if uuid?(id),
      do:
        {:ok,
         @base <>
           "/" <>
           id <> if(operation == :preview, do: "/operations/preview", else: "/authorization")},
      else: {:error, :invalid_id}
  end

  defp path(operation, {delegation, operation_id}) when operation in [:approve, :receipt] do
    if uuid?(delegation) and uuid?(operation_id),
      do:
        {:ok,
         @base <>
           "/" <> delegation <> "/operations/" <> operation_id <> "/" <> to_string(operation)},
      else: {:error, :invalid_id}
  end

  defp path(_, _), do: {:error, :invalid_id}
  defp uuid?(id), do: match?({:ok, _}, Ecto.UUID.cast(id))
  defp encoded_body(:token, body), do: URI.encode_query(body)
  defp encoded_body(_, body), do: Jason.encode!(body)

  defp bounded({:data, chunk}, {request, response}) do
    previous = response.body || ""

    if byte_size(previous) + byte_size(chunk) <= @limit do
      {:cont, {request, %{response | body: previous <> chunk}}}
    else
      {:halt,
       {request,
        %{response | body: "", private: Map.put(response.private, :admin_body_overflow, true)}}}
    end
  end

  defp decode(body) when is_binary(body) and byte_size(body) <= @limit do
    case Jason.decode(body) do
      {:ok, value} when is_map(value) -> {:ok, value}
      _ -> {:error, :invalid_admin_response}
    end
  end

  defp decode(_), do: {:error, :invalid_admin_response}
end
