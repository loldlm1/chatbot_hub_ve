defmodule AgenticAssistantPlatformVe.Assistant.ExecutionGuard do
  @moduledoc """
  Private per-turn authority shared by every model request, including summaries.

  A capability in trusted native context survives middleware option filtering.
  Permits are acquired by the actual wire owner and released on every exit path.
  State contains identities, counters and cancellation functions, never model IO.
  """
  use GenServer

  alias AgenticAssistantPlatformVe.Providers.{Admission, Cooldown, Credentials, Model}
  alias AgenticAssistantPlatformVe.Tenants
  alias AgenticAssistantPlatformVe.Tenants.Scope
  alias AgenticAssistantPlatformVe.Assistant.{LiveBudget, RequestAccounting}
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument

  @request_limit 8
  @turn_timeout 120_000
  @evidence_fields ~w(reference title url image_url description_excerpt external_id sku facts_source currency price price_ves price_usd reference_currency reference_price exchange_rate exchange_rate_updated_at price_updated_at in_stock available purchasable available_quantity updated_at)

  def open(scope, models, opts \\ []) do
    token = make_ref()
    args = [scope: scope, models: models, token: token, owner: self()] ++ opts

    with {:ok, pid} <- GenServer.start(__MODULE__, args), do: {:ok, {pid, token}}
  end

  def options(handle, model, opts \\ []) do
    purpose = Keyword.get(opts, :purpose, :answer)

    with :ok <- check(handle),
         {:ok, config} <- call(handle, {:allocate, model, purpose}) do
      config = %{config | deadline: min(config.deadline, now() + 45_000)}
      ref = config.request

      {:ok,
       [
         deadline: config.deadline,
         timeout: 45_000,
         max_output_bytes: config.max_output_bytes,
         max_response_bytes: 262_144,
         trace: false,
         trace?: false,
         resolve_connection: config.resolver,
         execution_check: fn -> check(handle) end,
         cancelled?: fn -> check(handle) != :ok end,
         before_wire: fn -> before_wire(handle, ref, config) end,
         register_cancel: fn fun -> register_cancel(handle, ref, fun) end,
         on_rate_limit: fn ms -> Cooldown.rate_limited(model, ms, name: config.cooldown) end,
         on_text: fn -> public_text(handle) end,
         native_errors: true,
         provider_options:
           if(config.live_acceptance, do: LiveBudget.provider_options(), else: []),
         after_request: fn -> call(handle, {:finish, ref}) end
       ] ++
         RequestAccounting.callbacks(
           config.scope,
           config.audit_request,
           fn ->
             {pid, token} = handle
             send(pid, {token, :accounting_failed})
           end,
           config.live_acceptance
         )}
    end
  end

  def remaining(handle), do: call(handle, :remaining)

  def check(handle) do
    case call(handle, :check_context) do
      {:check, callback} ->
        # Durable checks can wait on the database. Run them in the caller, never
        # in the authority server, so cancellation/transport closure stays live.
        with :ok <- durable_check(callback), do: call(handle, :check)

      result ->
        result
    end
  end

  def public_text(handle), do: call(handle, :public_text)
  def snapshot(handle), do: call(handle, :snapshot)
  def tool_round(handle), do: call(handle, :tool_round)
  def effective_model(handle, model), do: call(handle, {:effective_model, model})

  def authorize_scope(handle, %Scope{} = scope) do
    with :ok <- check(handle),
         :ok <- call(handle, {:scope, scope}),
         {:ok, _} <- Tenants.ensure_active_scope(scope),
         do: :ok
  end

  def authorize_scope(_, _), do: {:error, :forbidden}
  def start_tool(handle), do: call(handle, :start_tool)
  def register_products(handle, products), do: call(handle, {:register_products, products})
  def product_ids(handle, references), do: call(handle, {:product_ids, references})
  def record_evidence(handle, products), do: call(handle, {:record_evidence, products})
  def evidence(handle), do: call(handle, :evidence)

  def allow_fallback?(handle, reason), do: call(handle, {:fallback, reason}) == true

  def cancel(handle), do: call(handle, :cancel)

  def close(handle) do
    case call(handle, :close) do
      {:error, :cancelled} -> :ok
      result -> result
    end
  end

  @impl true
  def init(opts) do
    timeout = min(Keyword.get(opts, :timeout, @turn_timeout), @turn_timeout)
    Process.send_after(self(), :deadline, max(timeout, 0))

    {:ok,
     %{
       scope: Keyword.fetch!(opts, :scope),
       audit_run: if(opts[:audit_run], do: opts[:audit_run].id),
       accounting_failed: false,
       execution_check: Keyword.get(opts, :execution_check),
       models: Keyword.fetch!(opts, :models),
       token: Keyword.fetch!(opts, :token),
       owner: Process.monitor(Keyword.fetch!(opts, :owner)),
       resolver: Keyword.get(opts, :resolve_connection, &Credentials.resolve/1),
       live_acceptance: Keyword.get(opts, :live_acceptance),
       admission: Keyword.get(opts, :admission, Admission),
       cooldown: Keyword.get(opts, :cooldown, Cooldown),
       max_output_bytes: min(Keyword.get(opts, :max_output_bytes, 65_536), 65_536),
       deadline: now() + timeout,
       cancelled: false,
       public_text: false,
       fallback: false,
       tool_rounds: 0,
       tool_calls: 0,
       products: %{},
       evidence: [],
       evidence_by_reference: %{},
       dispatched: 0,
       requests: %{}
     }}
  end

  @impl true
  def handle_call({token, message}, from, %{token: token} = state),
    do: handle_authorized(message, from, state)

  def handle_call(_, _from, state), do: {:reply, {:error, :forbidden}, state}

  defp handle_authorized({:allocate, %Model{} = model, purpose}, _from, state) do
    cond do
      check_state(state) != :ok ->
        {:reply, check_state(state), state}

      purpose not in [:answer, :summary] ->
        {:reply, {:error, :invalid_request}, state}

      model.tenant_id != state.scope.tenant_id or model not in state.models ->
        {:reply, {:error, :forbidden}, state}

      model != selected_model(state) ->
        {:reply, {:error, :forbidden}, state}

      map_size(state.requests) >= @request_limit ->
        {:reply, {:error, :request_limit}, state}

      true ->
        allocate_request(state, model, purpose)
    end
  end

  defp handle_authorized({:allocate, _, _}, _from, state),
    do: {:reply, {:error, :forbidden}, state}

  defp handle_authorized({:wire, ref, permit}, {owner, _}, state) do
    cond do
      check_state(state) != :ok ->
        {:reply, check_state(state), state}

      get_in(state, [:requests, ref, :status]) != :allocated ->
        {:reply, {:error, :request_already_sent}, state}

      state.dispatched >= @request_limit ->
        {:reply, {:error, :request_limit}, state}

      true ->
        budget = if state.requests[ref].model.provider == :openrouter, do: state.live_acceptance

        result =
          with :ok <- LiveBudget.authorize(state.scope, state.live_acceptance),
               :ok <- acceptance_provider(state, state.requests[ref].model.provider),
               do:
                 RequestAccounting.dispatched(
                   state.scope,
                   state.requests[ref].audit_request,
                   budget
                 )

        case result do
          :ok ->
            claim_wire(state, ref, permit, owner)

          {:error, :accounting_unavailable} = error ->
            {:reply, error, %{state | accounting_failed: true}}

          error ->
            {:reply, error, state}
        end
    end
  end

  defp handle_authorized({:finish, ref}, _from, state), do: {:reply, :ok, finish(state, ref)}

  defp handle_authorized({:request_check, ref}, _from, state) do
    result =
      if get_in(state, [:requests, ref, :status]) == :allocated,
        do: check_state(state),
        else: {:error, :request_already_sent}

    {:reply, result, state}
  end

  defp handle_authorized({:register_cancel, ref, fun}, _from, state) do
    if check_state(state) == :ok and Map.has_key?(state.requests, ref) do
      {:reply, :ok, put_in(state, [:requests, ref, :cancel], fun)}
    else
      {:reply, :close, state}
    end
  end

  defp handle_authorized(:remaining, _from, state) do
    result =
      case check_state(state) do
        :ok -> {:ok, max(state.deadline - now(), 0)}
        error -> error
      end

    {:reply, result, state}
  end

  defp handle_authorized(:check_context, _from, state) do
    result =
      case check_state(state) do
        :ok when is_function(state.execution_check, 0) -> {:check, state.execution_check}
        other -> other
      end

    {:reply, result, state}
  end

  defp handle_authorized(:check, _from, state), do: {:reply, check_state(state), state}

  defp handle_authorized({:effective_model, model}, _from, state) do
    cond do
      model not in state.models -> {:reply, {:error, :forbidden}, state}
      check_state(state) != :ok -> {:reply, check_state(state), state}
      state.fallback -> {:reply, {:ok, selected_model(state)}, state}
      model != selected_model(state) -> {:reply, {:error, :forbidden}, state}
      true -> {:reply, {:ok, model}, state}
    end
  end

  defp handle_authorized(:tool_round, _from, state) do
    cond do
      check_state(state) != :ok -> {:reply, check_state(state), state}
      state.tool_rounds >= 4 -> {:reply, {:error, :tool_round_limit}, state}
      true -> {:reply, :ok, %{state | tool_rounds: state.tool_rounds + 1}}
    end
  end

  defp handle_authorized({:scope, scope}, _from, state) do
    result =
      if scope.tenant_id == state.scope.tenant_id and
           scope.tenant_public_id == state.scope.tenant_public_id,
         do: check_state(state),
         else: {:error, :forbidden}

    {:reply, result, state}
  end

  defp handle_authorized(:start_tool, _from, state) do
    cond do
      check_state(state) != :ok -> {:reply, check_state(state), state}
      state.tool_calls >= 20 -> {:reply, {:error, :tool_call_limit}, state}
      true -> {:reply, :ok, %{state | tool_calls: state.tool_calls + 1}}
    end
  end

  defp handle_authorized({:register_products, products}, _from, state) do
    valid =
      is_list(products) and length(products) <= 5 and
        Enum.all?(products, fn
          %ProductDocument{tenant_id: tenant, id: id, catalog_status: "active"} ->
            tenant == state.scope.tenant_id and is_integer(id) and id > 0

          _ ->
            false
        end)

    if check_state(state) == :ok and valid do
      added = Map.new(products, &{"p_#{&1.id}", &1.id})
      all = Map.merge(state.products, added)

      if map_size(all) <= 20 do
        {:reply, {:ok, added}, %{state | products: all}}
      else
        {:reply, {:error, :tool_call_limit}, state}
      end
    else
      {:reply, {:error, :forbidden}, state}
    end
  end

  defp handle_authorized({:product_ids, references}, _from, state) do
    if check_state(state) == :ok and is_list(references) and
         Enum.all?(references, &Map.has_key?(state.products, &1)) do
      {:reply, {:ok, Enum.map(references, &Map.fetch!(state.products, &1))}, state}
    else
      {:reply, {:error, :forbidden}, state}
    end
  end

  defp handle_authorized(:public_text, _from, state),
    do: {:reply, :ok, %{state | public_text: true}}

  defp handle_authorized({:record_evidence, products}, _from, state) do
    valid =
      is_list(products) and length(products) <= 5 and
        Enum.all?(products, fn product ->
          is_map(product) and Map.has_key?(state.products, product["reference"]) and
            Map.keys(product) -- @evidence_fields == [] and
            Enum.all?(Map.values(product), fn value ->
              is_nil(value) or is_boolean(value) or
                (is_integer(value) and value >= 0 and value <= 9_223_372_036_854_775_807) or
                (is_binary(value) and byte_size(value) <= 4_096 and String.valid?(value))
            end)
        end)

    if check_state(state) == :ok and valid do
      evidence =
        Enum.reduce(products, state.evidence_by_reference, fn product, evidence ->
          reference = product["reference"]
          Map.put(evidence, reference, prefer_evidence(evidence[reference], product))
        end)

      selected = Enum.map(products, &Map.fetch!(evidence, &1["reference"]))
      {:reply, {:ok, selected}, %{state | evidence: selected, evidence_by_reference: evidence}}
    else
      {:reply, {:error, :forbidden}, state}
    end
  end

  defp handle_authorized(:evidence, _from, state) do
    if check_state(state) == :ok,
      do: {:reply, {:ok, state.evidence}, state},
      else: {:reply, check_state(state), state}
  end

  defp handle_authorized({:fallback, reason}, _from, state) do
    allowed =
      check_state(state) == :ok and not state.fallback and not state.public_text and
        length(state.models) == 2 and
        reason in [:provider_unavailable, :provider_timeout, :rate_limited, :provider_cooldown]

    {:reply, allowed, %{state | fallback: state.fallback or allowed}}
  end

  defp handle_authorized(:snapshot, _from, state) do
    {:reply,
     Map.take(state, [:dispatched, :cancelled, :public_text, :fallback, :tool_rounds, :tool_calls]),
     state}
  end

  defp handle_authorized(:cancel, _from, state) do
    jobs = accounting_jobs(state, :cancelled)
    state = %{state | cancelled: true}
    Enum.each(callbacks(state), &safe_close/1)
    state = finish_all(state)
    RequestAccounting.cleanup(state.scope, jobs)
    {:reply, :ok, state}
  end

  defp handle_authorized(:close, _from, state), do: {:stop, :normal, :ok, state}

  defp prefer_evidence(%{"facts_source" => "live_facts"} = previous, current) do
    if current["facts_source"] != "live_facts" or older_fact?(previous, current),
      do: previous,
      else: current
  end

  defp prefer_evidence(_, current), do: current

  defp older_fact?(previous, current) do
    with prior when is_binary(prior) <- previous["updated_at"],
         next when is_binary(next) <- current["updated_at"],
         {:ok, prior, _} <- DateTime.from_iso8601(prior),
         {:ok, next, _} <- DateTime.from_iso8601(next) do
      DateTime.compare(next, prior) == :lt
    else
      _ -> false
    end
  end

  defp allocate_request(state, model, purpose) do
    case RequestAccounting.reserve(state.scope, state.audit_run, model, purpose) do
      {:error, reason} ->
        {:reply, {:error, reason}, %{state | accounting_failed: true}}

      {:ok, audit_request} ->
        ref = make_ref()

        config =
          Map.take(state, [:scope, :deadline, :resolver, :admission, :cooldown, :max_output_bytes])
          |> Map.put(:model, model)
          |> Map.put(:request, ref)
          |> Map.put(:audit_request, audit_request)
          |> Map.put(
            :live_acceptance,
            if(model.provider == :openrouter, do: state.live_acceptance)
          )
          |> Map.update!(:max_output_bytes, &if(purpose == :summary, do: min(&1, 512), else: &1))

        tracked = %{
          status: :allocated,
          sent: false,
          model: model,
          audit_request: audit_request,
          permit: nil,
          monitor: nil,
          cancel: nil
        }

        {:reply, {:ok, config}, put_in(state, [:requests, ref], tracked)}
    end
  end

  defp acceptance_provider(%{live_acceptance: handle}, :openai) when not is_nil(handle),
    do: {:error, :forbidden}

  defp acceptance_provider(_, _), do: :ok

  defp claim_wire(state, ref, permit, owner) do
    tracked = %{
      state.requests[ref]
      | status: :dispatched,
        sent: true,
        permit: permit,
        monitor: Process.monitor(owner)
    }

    state = %{
      state
      | dispatched: state.dispatched + 1,
        requests: Map.put(state.requests, ref, tracked)
    }

    {:reply, :ok, state}
  end

  @impl true
  def handle_info({:DOWN, monitor, :process, _pid, _reason}, %{owner: monitor} = state),
    do: {:stop, :normal, state}

  def handle_info({:DOWN, monitor, :process, _pid, _reason}, state) do
    ref =
      Enum.find_value(state.requests, fn {ref, tracked} ->
        if tracked.monitor == monitor, do: ref
      end)

    {:noreply, release_wire(state, ref)}
  end

  def handle_info({token, :accounting_failed}, %{token: token} = state),
    do: {:noreply, %{state | accounting_failed: true}}

  def handle_info(:deadline, state) do
    jobs = accounting_jobs(state, :ambiguous)
    state = %{state | cancelled: true}
    Enum.each(callbacks(state), &safe_close/1)
    state = finish_all(state)
    RequestAccounting.cleanup(state.scope, jobs)
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, state) do
    jobs = accounting_jobs(state, :ambiguous)
    Enum.each(callbacks(state), &safe_close/1)
    finish_all(state)
    RequestAccounting.cleanup(state.scope, jobs)
    :ok
  end

  @impl true
  def format_status(status) do
    Map.new(status, fn
      {:state, state} ->
        {:state,
         Map.take(state, [
           :dispatched,
           :cancelled,
           :public_text,
           :fallback,
           :tool_rounds,
           :tool_calls
         ])}

      {:message, _} ->
        {:message, :private_message}

      {:reason, _} ->
        {:reason, :assistant_process_failed}

      {:log, _} ->
        {:log, []}

      other ->
        other
    end)
  end

  defp before_wire(handle, ref, config) do
    with :ok <- check(handle),
         :ok <- call(handle, {:request_check, ref}),
         {:ok, _} <- Tenants.ensure_active_scope(config.scope),
         {:ok, wait_ms} <- Cooldown.reserve(config.model, name: config.cooldown),
         :ok <- wait_for_dispatch(handle, wait_ms, config.deadline),
         :ok <- Cooldown.check(config.model, name: config.cooldown),
         {:ok, _} <- Tenants.ensure_active_scope(config.scope),
         {:ok, permit} <- Admission.acquire(config.scope, name: config.admission) do
      case call(handle, {:wire, ref, permit}) do
        :ok ->
          :ok

        error ->
          release(permit, config.admission)
          error
      end
    end
  end

  defp wait_for_dispatch(handle, ms, deadline) do
    cond do
      now() + ms >= deadline ->
        {:error, :deadline_exceeded}

      check(handle) != :ok ->
        check(handle)

      ms <= 0 ->
        :ok

      true ->
        elapsed = min(ms, 25)
        Process.sleep(elapsed)
        wait_for_dispatch(handle, ms - elapsed, deadline)
    end
  end

  defp register_cancel(handle, ref, fun) do
    if call(handle, {:register_cancel, ref, fun}) != :ok, do: safe_close(fun)
    :ok
  end

  defp finish(state, ref) do
    state = release_wire(state, ref)

    case state.requests[ref] do
      nil ->
        state

      tracked ->
        put_in(state, [:requests, ref], %{
          tracked
          | status: :finished,
            permit: nil,
            monitor: nil,
            cancel: nil
        })
    end
  end

  defp release_wire(state, ref) do
    case state.requests[ref] do
      nil ->
        state

      tracked ->
        if tracked.monitor, do: Process.demonitor(tracked.monitor, [:flush])
        if tracked.permit, do: release(tracked.permit, state.admission)
        put_in(state, [:requests, ref], %{tracked | permit: nil, monitor: nil})
    end
  end

  defp accounting_jobs(state, sent_status) do
    for {_ref, tracked} <- state.requests,
        tracked.status != :finished and not is_nil(tracked.audit_request) do
      {tracked.audit_request, if(tracked.sent, do: sent_status, else: :cancelled)}
    end
  end

  defp finish_all(state), do: Enum.reduce(Map.keys(state.requests), state, &finish(&2, &1))

  defp callbacks(state),
    do: for({_ref, %{cancel: fun}} <- state.requests, is_function(fun, 0), do: fun)

  defp check_state(state) do
    cond do
      now() >= state.deadline -> {:error, :deadline_exceeded}
      state.cancelled -> {:error, :cancelled}
      state.accounting_failed -> {:error, :accounting_unavailable}
      true -> :ok
    end
  end

  defp call({pid, token}, message) when is_pid(pid) and is_reference(token) do
    GenServer.call(pid, {token, message})
  catch
    :exit, _ -> {:error, :cancelled}
  end

  defp call(_, _), do: {:error, :forbidden}

  defp durable_check(callback) do
    case callback.() do
      :ok ->
        :ok

      {:error, reason}
      when reason in [
             :cancelled,
             :deadline_exceeded,
             :stale_attempt,
             :stale_conversation,
             :tenant_inactive,
             :session_expired,
             :session_closed,
             :not_found,
             :forbidden
           ] ->
        {:error, reason}

      _ ->
        {:error, :event_unavailable}
    end
  rescue
    _ -> {:error, :event_unavailable}
  catch
    _, _ -> {:error, :event_unavailable}
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp selected_model(state),
    do: if(state.fallback, do: List.last(state.models), else: List.first(state.models))

  defp release(permit, server) do
    Admission.release(permit, name: server)
  catch
    :exit, _ -> :ok
  end

  defp safe_close(fun) do
    fun.()
  rescue
    _ -> :ok
  catch
    _, _ -> :ok
  end
end
