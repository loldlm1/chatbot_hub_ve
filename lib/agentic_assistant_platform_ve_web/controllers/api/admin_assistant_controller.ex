defmodule AgenticAssistantPlatformVeWeb.Api.AdminAssistantController do
  use AgenticAssistantPlatformVeWeb, :controller

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Approvals,
    Authorization,
    Conversations,
    EffectReconciliation,
    Sessions
  }

  alias AgenticAssistantPlatformVe.AgentRuntime.Traces

  plug :private_response

  def status(conn, _) do
    ref = conn.assigns.admin_assistant_ref

    case Sessions.snapshot(ref, ["pending", "ready"]) do
      {:ok, %{status: "pending", expires_at: expiry}, _} ->
        json(conn, %{connected: false, expires_at: expiry})

      {:ok, session, _} ->
        case Authorization.check(ref) do
          {:ok, authority} ->
            json(conn, %{
              connected: true,
              expires_at: session.expires_at,
              trace_access: authority.trace_access
            })

          error ->
            render_result(conn, error)
        end

      error ->
        render_result(conn, error)
    end
  end

  def create_conversation(conn, _),
    do:
      render_result(
        conn,
        Sessions.new_conversation(conn.assigns.admin_assistant_ref),
        201,
        :conversation
      )

  def show(conn, %{"id" => id}),
    do: render_result(conn, Conversations.show(conn.assigns.admin_assistant_ref, id))

  def turn(conn, %{"id" => id} = params),
    do:
      render_result(
        conn,
        Conversations.start_turn(
          conn.assigns.admin_assistant_ref,
          id,
          params["message"],
          params["client_turn_id"]
        ),
        202,
        :run
      )

  def run(conn, %{"id" => id}),
    do: render_result(conn, Conversations.run(conn.assigns.admin_assistant_ref, id), 200, :run)

  def cancel(conn, %{"id" => id}),
    do: render_result(conn, Conversations.cancel(conn.assigns.admin_assistant_ref, id), 200, :run)

  def approval(conn, %{"id" => id}),
    do: render_result(conn, Approvals.get(conn.assigns.admin_assistant_ref, id), 200, :approval)

  def decide(conn, %{"id" => id} = params),
    do:
      render_result(
        conn,
        Approvals.decide(
          conn.assigns.admin_assistant_ref,
          id,
          params["decision"],
          params["action_digest"]
        ),
        200,
        :approval
      )

  def reconcile(conn, %{"id" => id}),
    do:
      render_result(
        conn,
        EffectReconciliation.reconcile(conn.assigns.admin_assistant_ref, id),
        200,
        :effect
      )

  def traces(conn, _),
    do: render_result(conn, Traces.merchant_list(conn.assigns.admin_assistant_ref), 200, :runs)

  def trace(conn, %{"id" => id}),
    do:
      render_result(conn, Traces.merchant_show(conn.assigns.admin_assistant_ref, id), 200, :trace)

  def trace_content(conn, %{"id" => id, "event_id" => event}),
    do:
      render_result(
        conn,
        Traces.merchant_content(conn.assigns.admin_assistant_ref, id, event),
        200,
        :content
      )

  defp render_result(conn, result, status \\ 200, key \\ nil)

  defp render_result(conn, {:ok, value}, status, key),
    do: conn |> put_status(status) |> json(if(key, do: %{key => value}, else: value))

  defp render_result(conn, {:error, reason}, _, _) do
    status =
      cond do
        reason == :admin_authorization_required ->
          401

        reason == :not_found ->
          404

        reason == :trace_forbidden ->
          403

        reason in [
          :conversation_busy,
          :turn_conflict,
          :approval_unavailable,
          :effect_reconciliation_unavailable
        ] ->
          409

        true ->
          422
      end

    conn |> put_status(status) |> json(%{error: to_string(reason)})
  end

  defp private_response(conn, _),
    do:
      conn
      |> put_resp_header("cache-control", "no-store")
      |> put_resp_header("referrer-policy", "no-referrer")
end
