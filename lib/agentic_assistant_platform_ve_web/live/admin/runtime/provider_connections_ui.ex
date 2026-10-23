defmodule AgenticAssistantPlatformVeWeb.Admin.Runtime.ProviderConnectionsUI do
  @moduledoc false
  use AgenticAssistantPlatformVeWeb, :live_view
  alias AgenticAssistantPlatformVe.{Tenants, Organizations}

  @test_transport Application.compile_env(
                    :agentic_assistant_platform_ve,
                    :allow_provider_test_credentials,
                    false
                  )

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    ConnectionProfiles,
    Allowances,
    ProofRuns,
    OAuthLoopback
  }

  def initialize(socket, session) do
    ref =
      case Connections.owner_session(session["operator_token"]) do
        {:ok, ref} -> ref
        _ -> nil
      end

    scopes =
      Enum.map(Tenants.list_tenants(), &{"Tenant: #{&1.name}", "tenant:#{&1.id}"}) ++
        Enum.map(
          Organizations.list_organizations(),
          &{"Organization: #{&1.name}", "organization:#{&1.id}"}
        )

    socket
    |> put_private(:provider_owner_session, ref)
    |> assign(
      provider_scope: nil,
      provider_transport_ready: transport_ready?(),
      provider_scopes: scopes,
      provider_connections: [],
      provider_allowance: nil,
      provider_authorize_url: nil
    )
  end

  def event("scope", %{"scope" => value}, socket) do
    with {:ok, scope} <- parse_scope(value),
         {:ok, rows} <- Connections.list(ref(socket), scope) do
      {:noreply,
       assign(socket,
         provider_scope: scope,
         provider_connections: rows,
         provider_allowance: allowance(ref(socket), scope),
         provider_authorize_url: nil
       )}
    else
      _ -> failed(socket)
    end
  end

  def event(
        "key",
        %{"provider" => provider, "credential" => key},
        %{assigns: %{provider_transport_ready: true}} = socket
      ) do
    provider =
      case provider do
        "openai" -> :openai
        "openrouter" -> :openrouter
        _ -> nil
      end

    result(
      socket,
      Connections.put_api_key(ref(socket), socket.assigns.provider_scope, provider, key)
    )
  end

  def event("oauth", _, socket) do
    with :ok <- secure_endpoint(),
         {:ok, callback} <- OAuthLoopback.callback_uri(),
         {:ok, public} <-
           Connections.begin_oauth(ref(socket), socket.assigns.provider_scope, callback) do
      {:noreply, assign(socket, :provider_authorize_url, public.authorize_url)}
    else
      _ -> failed(socket)
    end
  end

  def event("disconnect", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         do:
           result(socket, Connections.disconnect(ref(socket), socket.assigns.provider_scope, id)),
         else: (_ -> failed(socket))
  end

  def event(
        "select",
        %{
          "connection_id" => id,
          "profile" => profile,
          "model" => model,
          "reasoning" => reasoning
        },
        socket
      ) do
    with {id, ""} <- Integer.parse(id),
         do:
           result(
             socket,
             ConnectionProfiles.select(
               ref(socket),
               socket.assigns.provider_scope,
               id,
               profile,
               model,
               reasoning
             )
           ),
         else: (_ -> failed(socket))
  end

  def event("discover", %{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         {:ok, connection} <- Connections.snapshot(ref(socket), socket.assigns.provider_scope, id),
         {:ok, _job} <-
           AgenticAssistantPlatformVe.Workers.ProviderCatalogWorker.enqueue(
             ref(socket),
             connection
           ) do
      {:noreply,
       put_flash(
         socket,
         :info,
         "Model discovery queued. Refresh connection status after completion."
       )}
    else
      _ -> failed(socket)
    end
  end

  def event("reload", _, socket), do: reload(socket)

  def event("prove", %{"id" => id, "profile" => profile}, socket) do
    with true <- transport_ready?(),
         {id, ""} <- Integer.parse(id),
         {:ok, _run} <- ProofRuns.enqueue(ref(socket), socket.assigns.provider_scope, id, profile) do
      {:noreply,
       put_flash(
         socket,
         :info,
         "Inference verification queued. Refresh connection status after completion."
       )}
    else
      _ -> failed(socket)
    end
  end

  def event("fallback", %{"enabled" => enabled}, socket) when enabled in ["true", "false"] do
    result(
      socket,
      Allowances.configure(ref(socket), socket.assigns.provider_scope, enabled == "true")
    )
  end

  def event(_, _, socket), do: failed(socket)

  defp result(socket, {:ok, _}), do: reload(assign(socket, :provider_authorize_url, nil))
  defp result(socket, _), do: failed(socket)

  defp reload(socket) do
    case Connections.list(ref(socket), socket.assigns.provider_scope) do
      {:ok, rows} ->
        {:noreply,
         assign(socket,
           provider_connections: rows,
           provider_allowance: allowance(ref(socket), socket.assigns.provider_scope)
         )}

      _ ->
        failed(socket)
    end
  end

  defp failed(socket),
    do:
      {:noreply,
       socket
       |> assign(:provider_authorize_url, nil)
       |> put_flash(
         :error,
         "Provider action unavailable. Check owner access, scope and connection status."
       )}

  defp ref(socket), do: socket.private[:provider_owner_session]

  defp allowance(ref, {:tenant, _} = scope) do
    case Allowances.status(ref, scope) do
      {:ok, status} -> status
      _ -> nil
    end
  end

  defp allowance(_, _), do: nil

  defp dollars(micros),
    do:
      micros
      |> Decimal.new()
      |> Decimal.div(1_000_000)
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)

  if @test_transport do
    defp transport_ready?, do: true
  else
    defp transport_ready?, do: secure_endpoint() == :ok
  end

  defp secure_endpoint do
    alias AgenticAssistantPlatformVeWeb.Endpoint

    AgenticAssistantPlatformVe.AgentRuntime.Transport.native_endpoint(
      http: Endpoint.config(:http),
      https: Endpoint.config(:https),
      url: Endpoint.config(:url)
    )
  end

  defp parse_scope(value) when is_binary(value) do
    case String.split(value, ":", parts: 2) do
      [kind, id] when kind in ["tenant", "organization"] ->
        case Integer.parse(id) do
          {id, ""} when id > 0 ->
            {:ok, {if(kind == "tenant", do: :tenant, else: :organization), id}}

          _ ->
            :error
        end

      _ ->
        :error
    end
  end

  defp parse_scope(_), do: :error

  attr :provider_scope, :any, required: true
  attr :provider_transport_ready, :boolean, required: true
  attr :provider_scopes, :list, required: true
  attr :provider_connections, :list, required: true
  attr :provider_authorize_url, :string, default: nil
  attr :provider_allowance, :any, default: nil

  def panel(assigns) do
    ~H"""
    <section
      class="mb-6 space-y-4 rounded-lg border border-base-300 p-4"
      aria-labelledby="provider-title"
    >
      <h2 id="provider-title" class="font-semibold">Agent provider connections</h2>
      <p>
        New runtime connections stay unavailable until exact model, reasoning and completed inference are verified.
      </p>
      <.form for={%{}} id="provider-scope-form" phx-submit="provider:scope">
        <.input
          name="scope"
          type="select"
          label="Account scope"
          value=""
          options={@provider_scopes}
          prompt="Choose a scope"
        />
        <button class="btn btn-sm" type="submit">Select scope</button>
      </.form>
      <p :if={!@provider_transport_ready}>
        Configure native HTTPS before entering provider credentials.
      </p>
      <div
        :if={@provider_allowance}
        id="fallback-allowance"
        class="space-y-2 rounded border border-base-300 p-3"
      >
        <h3 class="font-semibold">OpenRouter extra allowance</h3>
        <p>USD 10 per UTC calendar month, without rollover. Unknown charges remain reserved.</p>
        <p>
          {if @provider_allowance.enabled, do: "Enabled", else: "Disabled"} ·
          Available USD {dollars(@provider_allowance.available_micros)} ·
          Reserved USD {dollars(@provider_allowance.held_micros)}
        </p>
        <button
          type="button"
          id="fallback-toggle"
          class="btn btn-sm"
          phx-click="provider:fallback"
          phx-value-enabled={to_string(!@provider_allowance.enabled)}
        >
          {if @provider_allowance.enabled,
            do: "Disable extra allowance",
            else: "Enable extra allowance"}
        </button>
      </div>
      <div :if={@provider_scope && @provider_transport_ready} class="space-y-4">
        <button type="button" class="btn btn-sm" phx-click="provider:oauth">
          Connect OpenAI with OAuth
        </button>
        <a
          :if={@provider_authorize_url}
          href={@provider_authorize_url}
          rel="noreferrer noopener"
          target="_blank"
          class="link"
        >
          Continue official OpenAI sign-in
        </a>
        <.form for={%{}} id="provider-key-form" phx-submit="provider:key" phx-trigger-action={false}>
          <.input
            name="provider"
            type="select"
            label="Explicit API provider"
            value="openai"
            options={[{"OpenAI API", "openai"}, {"OpenRouter fallback", "openrouter"}]}
          />
          <.input
            name="credential"
            type="password"
            label="API credential"
            value=""
            autocomplete="new-password"
          />
          <button class="btn btn-sm" type="submit">Save encrypted credential</button>
        </.form>
        <button type="button" class="btn btn-sm" phx-click="provider:reload">
          Refresh connection status
        </button>
        <article
          :for={row <- @provider_connections}
          id={"provider-connection-#{row.id}"}
          class="space-y-2 border-t border-base-300 pt-3"
        >
          <p>{row.provider} · {row.auth_mode} · {row.status}</p>
          <div :for={{profile, selection} <- row.selections}>
            <p>{profile}: {selection["model"]} / {selection["reasoning"]}</p>
            <button
              type="button"
              class="btn btn-sm"
              id={"provider-prove-#{row.id}-#{profile}"}
              phx-click="provider:prove"
              phx-value-id={row.id}
              phx-value-profile={profile}
            >
              Verify {profile} inference
            </button>
          </div>
          <button class="btn btn-sm" phx-click="provider:discover" phx-value-id={row.id}>
            Discover account models
          </button>
          <button class="btn btn-sm" phx-click="provider:disconnect" phx-value-id={row.id}>
            Disconnect
          </button>
          <.form for={%{}} id={"provider-select-#{row.id}"} phx-submit="provider:select">
            <.input type="hidden" name="connection_id" value={row.id} />
            <.input
              name="profile"
              type="select"
              label="Profile"
              value="storefront"
              options={[{"Storefront", "storefront"}, {"Admin", "admin"}]}
            />
            <.input name="model" type="text" label="Exact account model ID" value="" />
            <.input
              name="reasoning"
              type="select"
              label="Reasoning"
              value="low"
              options={[{"Low", "low"}, {"Medium", "medium"}, {"High", "high"}]}
            />
            <button class="btn btn-sm" type="submit">Select supported model</button>
          </.form>
        </article>
      </div>
    </section>
    """
  end
end
