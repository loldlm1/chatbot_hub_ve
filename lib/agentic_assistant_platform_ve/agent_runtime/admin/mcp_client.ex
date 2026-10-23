defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.MCPClient do
  @moduledoc "Native MCP JSON-RPC over the fixed per-person, per-store transport."
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Client, Content}
  def discover(authority, opts \\ []), do: rpc(authority, "tools/list", %{}, opts)

  def call(authority, name, arguments, opts \\ []) do
    with {:ok, result} <- rpc(authority, "tools/call", %{name: name, arguments: arguments}, opts),
         false <- result["isError"] == true,
         data when is_map(data) <- result["structuredContent"] do
      {:ok, Content.scrub(data, [authority.bearer, authority.integration.encrypted_token])}
    else
      _ -> {:error, :native_tool_unavailable}
    end
  end

  defp rpc(authority, method, params, opts) do
    id = Ecto.UUID.generate()
    body = %{jsonrpc: "2.0", id: id, method: method, params: params}

    case Client.request(
           authority.integration,
           :mcp,
           authority.delegation_id,
           body,
           authority.bearer,
           opts
         ) do
      {:ok, %{"jsonrpc" => "2.0", "id" => ^id, "result" => result}} when is_map(result) ->
        {:ok, result}

      _ ->
        {:error, :native_tool_unavailable}
    end
  end
end
