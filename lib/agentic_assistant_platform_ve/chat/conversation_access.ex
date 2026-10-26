defmodule AgenticAssistantPlatformVe.Chat.ConversationAccess do
  @moduledoc "One-time anonymous capability issuance and fresh conversation authorization."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Repo, Tenants}
  alias AgenticAssistantPlatformVe.Chat.{Session, SessionStore}
  @private [log: false, telemetry_event: nil, timeout: 3_000]

  def create(scope, origin) do
    capability = "cvc_" <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    with {:ok, session} <-
           SessionStore.start_session(scope, %{
             origin: origin,
             capability_digest: :crypto.hash(:sha256, capability)
           }) do
      {:ok, %{session: session, capability: capability}}
    end
  end

  def authorize(scope, public_id, origin, capability)
      when is_binary(capability) and byte_size(capability) == 47 and is_binary(public_id) and
             byte_size(public_id) <= 96 do
    with {:ok, _} <- Tenants.ensure_active_scope(scope),
         %Session{} = session <-
           Repo.one(
             from(s in Session,
               where: s.tenant_id == ^scope.tenant_id and s.public_id == ^public_id
             ),
             @private
           ),
         true <- valid?(session.capability_digest, capability) do
      SessionStore.with_locked(scope, session.id, fn current ->
        if not valid?(current.capability_digest, capability),
          do: Repo.rollback(:invalid_session)

        SessionStore.require_origin!(scope, current, origin)
        current
      end)
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_session}
    end
  end

  def authorize(_, _, _, _), do: {:error, :invalid_session}

  defp valid?(digest, capability) when is_binary(digest) and byte_size(digest) == 32,
    do: Plug.Crypto.secure_compare(digest, :crypto.hash(:sha256, capability))

  defp valid?(_, _), do: false
end
