defmodule AgenticAssistantPlatformVe.AdminOperations.ReturnPath do
  @moduledoc """
  Validates bounded internal return targets for admin investigation navigation.
  """

  @maximum_bytes 768

  @spec session(integer(), term()) :: String.t()
  def session(tenant_id, candidate) do
    fallback = "/admin/tenants/#{tenant_id}/conversations"
    allow(candidate, [fallback], fallback)
  end

  @spec turn(integer(), String.t(), term()) :: String.t()
  def turn(tenant_id, session_id, candidate) do
    fallback = "/admin/tenants/#{tenant_id}/conversations/#{session_id}"
    allow(candidate, ["/admin/tenants/#{tenant_id}/conversations"], fallback)
  end

  @spec attempt(integer(), map(), term()) :: String.t()
  def attempt(tenant_id, audit, candidate) do
    fallback = attempt_fallback(tenant_id, audit)

    allow(
      candidate,
      [
        "/admin/analytics",
        "/admin/tenants/#{tenant_id}/conversations",
        "/admin/tenants/#{tenant_id}/turns",
        "/admin/tenants/#{tenant_id}/llm-operations"
      ],
      fallback
    )
  end

  @spec allow(term(), [String.t()], String.t()) :: String.t()
  def allow(candidate, prefixes, fallback)

  def allow(candidate, prefixes, fallback)
      when is_binary(candidate) and is_list(prefixes) and is_binary(fallback) do
    if byte_size(candidate) <= @maximum_bytes and safe_uri?(candidate) and
         Enum.any?(prefixes, &matches_prefix?(candidate, &1)) do
      candidate
    else
      fallback
    end
  end

  def allow(_candidate, _prefixes, fallback), do: fallback

  defp safe_uri?(candidate) do
    uri = URI.parse(candidate)

    uri.scheme == nil and uri.host == nil and uri.userinfo == nil and uri.port == nil and
      uri.fragment == nil and is_binary(uri.path) and String.starts_with?(uri.path, "/admin") and
      not String.starts_with?(uri.path, "//") and
      not String.contains?(candidate, ["\\", "\0", "\r", "\n"])
  end

  defp matches_prefix?(candidate, prefix) do
    path = URI.parse(candidate).path
    path == prefix or String.starts_with?(path, prefix <> "/")
  end

  defp attempt_fallback(tenant_id, %{session: %{id: session_id}})
       when is_binary(session_id),
       do: "/admin/tenants/#{tenant_id}/conversations/#{session_id}"

  defp attempt_fallback(tenant_id, _audit),
    do: "/admin/tenants/#{tenant_id}/llm-operations"
end
