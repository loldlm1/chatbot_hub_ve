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
    ConnectionActivity,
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
    |> put_private(:provider_poll, nil)
    |> assign(
      provider_scope: nil,
      provider_transport_ready: transport_ready?(),
      provider_scopes: scopes,
      provider_connections: [],
      provider_drafts: %{},
      provider_poll_expired: false,
      provider_allowance: nil,
      provider_authorize_url: nil
    )
  end

  def event("scope", %{"scope" => value}, socket) do
    with {:ok, scope} <- parse_scope(value) do
      socket
      |> stop_poll()
      |> assign(provider_scope: scope, provider_drafts: %{}, provider_authorize_url: nil)
      |> reload()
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
      reload(assign(socket, :provider_authorize_url, public.authorize_url))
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
        "draft",
        %{"connection_id" => id} = params,
        socket
      ) do
    case Enum.find(socket.assigns.provider_connections, &(to_string(&1.id) == id)) do
      nil ->
        failed(socket)

      row ->
        draft = draft(row, Map.take(params, ~w(profile model reasoning)))

        {:noreply,
         assign(socket, :provider_drafts, Map.put(socket.assigns.provider_drafts, row.id, draft))}
    end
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
      reload(put_flash(socket, :info, "Model discovery queued. Status updates automatically."))
    else
      _ -> failed(socket)
    end
  end

  def event("refresh", %{"id" => id, "version" => version}, socket)
      when is_binary(id) and is_binary(version) do
    with true <- transport_ready?(),
         {id, ""} <- Integer.parse(id),
         {version, ""} <- Integer.parse(version),
         {:ok, _} <-
           AgenticAssistantPlatformVe.Workers.ProviderRefreshWorker.enqueue(
             ref(socket),
             socket.assigns.provider_scope,
             id,
             version
           ) do
      reload(
        put_flash(
          socket,
          :info,
          "Session refresh queued. Verify each selected profile again after renewal."
        )
      )
    else
      _ -> failed(socket)
    end
  end

  def event("reload", _, socket), do: reload(socket)

  def event("prove", %{"id" => id, "profile" => profile}, socket) do
    with true <- transport_ready?(),
         {id, ""} <- Integer.parse(id),
         {:ok, _run} <- ProofRuns.enqueue(ref(socket), socket.assigns.provider_scope, id, profile) do
      reload(
        put_flash(socket, :info, "Inference verification queued. Status updates automatically.")
      )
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

  defp result(socket, {:error, reason})
       when reason in [
              :unsupported_model,
              :unsupported_reasoning,
              :unsupported_tools,
              :unsupported_context
            ],
       do:
         {:noreply,
          put_flash(
            socket,
            :error,
            "Choose an available account model and a supported reasoning level. Discover models again if the account changed."
          )}

  defp result(socket, _), do: failed(socket)

  defp reload(socket), do: refresh(stop_poll(socket), nil)

  defp refresh(socket, deadline) do
    case ConnectionActivity.snapshot(ref(socket), socket.assigns.provider_scope) do
      {:ok, %{connections: rows, oauth: oauth, pending?: pending}} ->
        drafts = Map.new(rows, &{&1.id, draft(&1, socket.assigns.provider_drafts[&1.id] || %{})})
        url = if oauth == :pending, do: socket.assigns.provider_authorize_url

        socket =
          assign(socket,
            provider_connections: rows,
            provider_drafts: drafts,
            provider_authorize_url: url,
            provider_allowance: allowance(ref(socket), socket.assigns.provider_scope)
          )

        {:noreply, watch(socket, pending, deadline)}

      {:error, :unauthorized} ->
        {:noreply, socket |> clear_scope() |> redirect(to: ~p"/admin/login")}

      _ ->
        failed(clear_scope(socket))
    end
  end

  def info({:provider_poll, generation}, socket) do
    case socket.private[:provider_poll] do
      %{generation: ^generation, scope: scope, deadline: deadline}
      when scope == socket.assigns.provider_scope ->
        refresh(stop_poll(socket), deadline)

      _ ->
        {:noreply, socket}
    end
  end

  def info(_, socket), do: {:noreply, socket}

  def teardown(socket) do
    stop_poll(socket)
    :ok
  end

  defp watch(socket, pending, deadline) do
    deadline = deadline || System.monotonic_time(:millisecond) + 300_000
    expired = pending and System.monotonic_time(:millisecond) >= deadline
    socket = assign(socket, :provider_poll_expired, expired)

    cond do
      not connected?(socket) -> socket
      pending and not expired -> schedule(socket, 1_500, deadline, :activity)
      not pending -> watch_expiry(socket)
      true -> socket
    end
  end

  defp watch_expiry(socket) do
    case expiry_delay(socket.assigns.provider_connections, DateTime.utc_now()) do
      nil -> socket
      delay -> schedule(socket, delay, nil, :expiry)
    end
  end

  @doc false
  def expiry_delay(rows, now) do
    delays =
      for row <- rows,
          row.auth_mode == "oauth",
          row.activity.availability in [:ready, :unverified],
          not is_nil(row.expires_at),
          do: max(0, DateTime.diff(row.expires_at, now, :millisecond) + 25)

    Enum.min(delays, fn -> nil end)
  end

  defp schedule(socket, delay, deadline, kind) do
    generation = make_ref()
    timer = Process.send_after(self(), {:provider_poll, generation}, delay)

    put_private(socket, :provider_poll, %{
      generation: generation,
      timer: timer,
      scope: socket.assigns.provider_scope,
      deadline: deadline,
      kind: kind
    })
  end

  defp stop_poll(socket) do
    if watch = socket.private[:provider_poll], do: Process.cancel_timer(watch.timer)
    put_private(socket, :provider_poll, nil)
  end

  defp clear_scope(socket) do
    socket
    |> stop_poll()
    |> assign(
      provider_scope: nil,
      provider_connections: [],
      provider_drafts: %{},
      provider_allowance: nil,
      provider_authorize_url: nil,
      provider_poll_expired: false
    )
  end

  defp draft(row, values) do
    models = row.catalog["models"]

    profile =
      if(values["profile"] in ["storefront", "admin"], do: values["profile"], else: "storefront")

    selected = row.selections[profile] || %{}

    model =
      Enum.find(models, &(&1["slug"] == values["model"])) ||
        Enum.find(models, &(&1["slug"] == selected["model"])) || List.first(models)

    efforts = if model, do: model["reasoning_efforts"], else: []

    %{
      "profile" => profile,
      "model" => if(model, do: model["slug"], else: ""),
      "reasoning" =>
        cond do
          values["reasoning"] in efforts ->
            values["reasoning"]

          model && model["slug"] == selected["model"] && selected["reasoning"] in efforts ->
            selected["reasoning"]

          true ->
            List.first(efforts) || ""
        end
    }
  end

  defp efforts(row, draft) do
    model = Enum.find(row.catalog["models"], &(&1["slug"] == draft["model"]))
    if model, do: model["reasoning_efforts"], else: []
  end

  defp selectable?(row, draft) do
    match?(
      {:ok, _},
      AgenticAssistantPlatformVe.AgentRuntime.Inference.ModelCatalog.select(
        row.catalog["models"],
        draft["model"],
        draft["reasoning"]
      )
    )
  end

  defp usable?(row), do: row.activity.availability in [:ready, :unverified]
  defp scope_value({kind, id}), do: "#{kind}:#{id}"
  defp scope_value(_), do: ""

  defp discovery_label(:queued), do: "Discovery queued"
  defp discovery_label(:running), do: "Discovering account models"
  defp discovery_label(:completed), do: "Discovery completed"

  defp discovery_label(:unavailable),
    do: "Discovery unavailable. Check account access, then try again."

  defp discovery_label(_), do: "Discover the account models to load current choices."
  defp refresh_label(:queued), do: "Session refresh queued"
  defp refresh_label(:running), do: "Refreshing OpenAI session"
  defp refresh_label(:completed), do: "Session refreshed. Verify each selected profile again."
  defp refresh_label(:unavailable), do: "Session refresh unavailable. Check connection status."
  defp refresh_label(_), do: ""

  defp proof_label(:verified), do: "Verified for this credential version"
  defp proof_label(:queued), do: "Verification queued"
  defp proof_label(:running), do: "Verifying inference"

  defp proof_label(:unavailable),
    do: "Verification did not complete. Check account access, then try again."

  defp proof_label(_), do: "Not verified"

  defp availability_label(:ready),
    do: "Connected. At least one selected profile has verified inference."

  defp availability_label(:expired),
    do: "OpenAI session expired. Refresh or reconnect the account before verification."

  defp availability_label(:refreshing), do: "Refreshing credentials. Inference is paused."
  defp availability_label(:reauthorization), do: "Sign-in required. Connect the account again."
  defp availability_label(:disabled), do: "Disconnected."

  defp availability_label(_),
    do: "Connected. Select and verify each profile before using inference."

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
  attr :provider_drafts, :map, default: %{}
  attr :provider_poll_expired, :boolean, default: false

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
          value={scope_value(@provider_scope)}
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
        <p :if={@provider_poll_expired} role="status">
          Automatic updates paused. Refresh connection status to check again.
        </p>
        <article
          :for={row <- @provider_connections}
          id={"provider-connection-#{row.id}"}
          class="space-y-2 border-t border-base-300 pt-3"
        >
          <p>{row.provider} · {row.auth_mode} · {row.status}</p>
          <p id={"provider-availability-#{row.id}"}>
            {availability_label(row.activity.availability)}
          </p>
          <p role="status" id={"provider-discovery-#{row.id}"}>
            {discovery_label(row.activity.discovery)}
          </p>
          <p :if={row.auth_mode == "oauth"} role="status" id={"provider-refresh-status-#{row.id}"}>
            {refresh_label(row.activity.refresh)}
          </p>
          <button
            :if={row.provider == "openai" && row.auth_mode == "oauth"}
            id={"provider-refresh-#{row.id}"}
            class="btn btn-sm"
            phx-click="provider:refresh"
            phx-value-id={row.id}
            phx-value-version={row.auth_version}
            disabled={
              row.status not in ["ready", "pending_proof"] || row.activity.availability == :refreshing ||
                row.activity.refresh in [:queued, :running]
            }
          >
            Refresh OpenAI session
          </button>
          <p>{length(row.catalog["models"])} available account models</p>
          <div :for={{profile, selection} <- row.selections}>
            <p>{profile}: {selection["model"]} / {selection["reasoning"]}</p>
            <p role="status" id={"provider-proof-status-#{row.id}-#{profile}"}>
              {proof_label(row.activity.proofs[profile])}
            </p>
            <button
              type="button"
              class="btn btn-sm"
              id={"provider-prove-#{row.id}-#{profile}"}
              phx-click="provider:prove"
              phx-value-id={row.id}
              phx-value-profile={profile}
              disabled={!usable?(row) || row.activity.proofs[profile] in [:queued, :running]}
            >
              Verify {profile} inference
            </button>
          </div>
          <button
            class="btn btn-sm"
            phx-click="provider:discover"
            phx-value-id={row.id}
            disabled={!usable?(row) || row.activity.discovery in [:queued, :running]}
          >
            Discover account models
          </button>
          <button class="btn btn-sm" phx-click="provider:disconnect" phx-value-id={row.id}>
            Disconnect
          </button>
          <p :if={row.catalog["models"] == []}>Discover account models before choosing a profile.</p>
          <.form
            :if={row.catalog["models"] != []}
            for={%{}}
            id={"provider-select-#{row.id}"}
            phx-submit="provider:select"
            phx-change="provider:draft"
          >
            <.input type="hidden" name="connection_id" value={row.id} />
            <.input
              name="profile"
              type="select"
              label="Profile"
              id={"provider-profile-#{row.id}"}
              value={@provider_drafts[row.id]["profile"]}
              options={[{"Storefront", "storefront"}, {"Admin", "admin"}]}
            />
            <.input
              name="model"
              id={"provider-model-#{row.id}"}
              type="select"
              label="Account model"
              value={@provider_drafts[row.id]["model"]}
              options={
                Enum.map(
                  row.catalog["models"],
                  &{"#{&1["display_name"]} · #{&1["slug"]}", &1["slug"]}
                )
              }
            />
            <.input
              name="reasoning"
              type="select"
              label="Reasoning"
              id={"provider-reasoning-#{row.id}"}
              value={@provider_drafts[row.id]["reasoning"]}
              options={Enum.map(efforts(row, @provider_drafts[row.id]), &{String.capitalize(&1), &1})}
            />
            <button
              class="btn btn-sm"
              type="submit"
              disabled={!usable?(row) || !selectable?(row, @provider_drafts[row.id])}
            >
              Select supported model
            </button>
          </.form>
        </article>
      </div>
    </section>
    """
  end
end
