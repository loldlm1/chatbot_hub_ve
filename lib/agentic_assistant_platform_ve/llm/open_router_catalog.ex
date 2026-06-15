defmodule AgenticAssistantPlatformVe.LLM.OpenRouterCatalog do
  @moduledoc """
  Platform-level OpenRouter model catalog.

  Only validated and enabled records are tenant-selectable and runtime-routeable.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModel
  alias AgenticAssistantPlatformVe.LLM.OpenRouterModelValidationRun
  alias AgenticAssistantPlatformVe.LLM.OpenRouterProviderEndpoint
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Workers.OpenRouterModelValidationWorker
  alias AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorker

  @max_validation_attempts 3

  @model_attrs [
    :model_id,
    :label,
    :status,
    :enabled,
    :catalog_position,
    :validation_attempt_count,
    :prompt_micros_per_million,
    :completion_micros_per_million,
    :currency,
    :context_length,
    :max_completion_tokens,
    :capabilities,
    :metadata,
    :last_synced_at,
    :validated_at,
    :disabled_at
  ]

  @run_attrs [
    :chat_session_id,
    :step_summaries,
    :safe_failure_code,
    :safe_failure_message,
    :metadata
  ]

  def max_validation_attempts, do: @max_validation_attempts

  def list_models(opts \\ []) do
    OpenRouterModel
    |> maybe_filter_status(Keyword.get(opts, :status))
    |> order_by([model], asc: model.catalog_position, asc: model.model_id)
    |> Repo.all()
  end

  def get_model!(id), do: Repo.get!(OpenRouterModel, id)

  def latest_validation_run(model_or_id) do
    with {:ok, %OpenRouterModel{} = model} <- fetch_model(model_or_id) do
      OpenRouterModelValidationRun
      |> where([run], run.open_router_model_id == ^model.id)
      |> order_by([run], desc: run.attempt_number, desc: run.id)
      |> limit(1)
      |> Repo.one()
    else
      {:error, _reason} -> nil
    end
  end

  def list_provider_endpoints(model_or_id) do
    with {:ok, %OpenRouterModel{} = model} <- fetch_model(model_or_id) do
      OpenRouterProviderEndpoint
      |> where([endpoint], endpoint.open_router_model_id == ^model.id)
      |> order_by([endpoint],
        desc: endpoint.eligible,
        desc: endpoint.weighted_score,
        asc: endpoint.provider_slug
      )
      |> Repo.all()
    else
      {:error, _reason} -> []
    end
  end

  def fetch_model_by_model_id(model_id) when is_binary(model_id) do
    model_id = OpenRouterModel.normalize_model_id(model_id)

    case Repo.get_by(OpenRouterModel, model_id: model_id) do
      %OpenRouterModel{} = model -> {:ok, model}
      nil -> {:error, :not_found}
    end
  end

  def fetch_model_by_model_id(_model_id), do: {:error, :not_found}

  def fetch_model_by_route_id("openrouter/" <> model_id), do: fetch_model_by_model_id(model_id)
  def fetch_model_by_route_id(_route_id), do: {:error, :not_found}

  def fetch_validated_model_by_route_id(route_id) do
    with {:ok, %OpenRouterModel{} = model} <- fetch_model_by_route_id(route_id),
         true <- model.status == "validated" and model.enabled do
      {:ok, model}
    else
      _reason -> {:error, :not_found}
    end
  end

  def add_model(model_id, attrs \\ %{})

  def add_model(model_id, attrs) when is_binary(model_id) do
    enqueue_validation? = attr_value(attrs, :enqueue_validation?, true)
    normalized_model_id = OpenRouterModel.normalize_model_id(model_id)

    attrs =
      attrs
      |> normalize_attrs(@model_attrs)
      |> Map.merge(%{
        model_id: normalized_model_id,
        status: "pending_validation",
        enabled: true,
        validation_attempt_count: 0
      })
      |> put_new_lazy(:catalog_position, &next_catalog_position/0)

    %OpenRouterModel{}
    |> OpenRouterModel.changeset(attrs)
    |> Repo.insert()
    |> case do
      {:ok, %OpenRouterModel{} = model} ->
        record_model_audit("system.openrouter_model.add", model)
        maybe_enqueue_validation(model, enqueue_validation?)
        {:ok, model}

      {:error, changeset} ->
        if unique_model_id_error?(changeset) do
          fetch_model_by_model_id(normalized_model_id)
        else
          {:error, changeset}
        end
    end
  end

  def add_model(_model_id, _attrs), do: {:error, :invalid_model_id}

  def validated_models do
    OpenRouterModel
    |> where([model], model.status == "validated")
    |> where([model], model.enabled == true)
    |> order_by([model], asc: model.catalog_position, asc: model.model_id)
    |> Repo.all()
  end

  def validated_route_ids do
    Enum.map(validated_models(), &OpenRouterModel.route_id/1)
  end

  def default_route_ids, do: validated_route_ids()
  def tenant_selectable_route_ids, do: validated_route_ids()

  def route_state(route_id) when is_binary(route_id) do
    case fetch_model_by_route_id(route_id) do
      {:ok, %OpenRouterModel{} = model} ->
        %{
          route_id: OpenRouterModel.route_id(model),
          model_id: model.model_id,
          label: model.label || model.model_id,
          status: model.status,
          enabled: model.enabled,
          selectable?: model.status == "validated" and model.enabled
        }

      {:error, :not_found} ->
        %{
          route_id: route_id,
          model_id: nil,
          label: route_id,
          status: "unknown",
          enabled: false,
          selectable?: false
        }
    end
  end

  def route_states(route_ids) when is_list(route_ids), do: Enum.map(route_ids, &route_state/1)
  def route_states(_route_ids), do: []

  def reorder_validated_models(model_refs) when is_list(model_refs) do
    transaction_result(fn ->
      models =
        OpenRouterModel
        |> where([model], model.status == "validated")
        |> where([model], model.enabled == true)
        |> order_by([model], asc: model.catalog_position, asc: model.model_id)
        |> lock("FOR UPDATE")
        |> Repo.all()

      current_ids = Enum.map(models, & &1.id)

      with {:ok, submitted_ids} <- resolve_order_refs(model_refs, models),
           :ok <- ensure_orderable_ids(submitted_ids, current_ids) do
        position_by_id =
          (submitted_ids ++ (current_ids -- submitted_ids))
          |> Enum.with_index(1)
          |> Map.new()

        reordered =
          models
          |> Enum.map(fn model ->
            update_model!(model, %{catalog_position: Map.fetch!(position_by_id, model.id)})
          end)
          |> Enum.sort_by(& &1.catalog_position)

        record_model_reorder_audit(reordered)

        {:ok, reordered}
      end
    end)
  end

  def reorder_validated_models(_model_refs), do: {:error, :invalid_order}

  def start_validation(model_or_id) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      cond do
        model.status in ["pending_validation", "validation_failed"] and
            model.validation_attempt_count < @max_validation_attempts ->
          now = DateTime.utc_now(:second)
          attempt_number = model.validation_attempt_count + 1

          model =
            update_model!(model, %{
              status: "validating",
              validation_attempt_count: attempt_number,
              disabled_at: nil
            })

          validation_run =
            insert_validation_run!(%{
              open_router_model_id: model.id,
              attempt_number: attempt_number,
              status: "validating",
              started_at: now,
              step_summaries: %{},
              metadata: %{}
            })

          record_model_audit("system.openrouter_model.validation_started", model, %{
            validation_run_id: validation_run.id
          })

          {:ok, %{model: model, validation_run: validation_run}}

        model.status in ["pending_validation", "validation_failed"] ->
          discarded = discard_model!(model)
          record_model_audit("system.openrouter_model.discard", discarded)
          {:ok, %{model: discarded, validation_run: nil}}

        true ->
          {:error, :not_retryable}
      end
    end)
  end

  def retry_validation(model_or_id), do: start_validation(model_or_id)

  def enqueue_validation(model_or_id, opts \\ []) do
    with {:ok, %OpenRouterModel{} = model} <- fetch_model(model_or_id),
         :ok <- ensure_retryable_for_enqueue(model),
         {:ok, job} <- OpenRouterModelValidationWorker.enqueue(model.id, opts) do
      if model.status == "validation_failed" do
        record_model_audit("system.openrouter_model.validation_retry_enqueued", model, %{
          attempt_count: model.validation_attempt_count
        })
      end

      {:ok, job}
    end
  end

  def sync_metadata(model_or_id, model_attrs, endpoint_attrs) when is_list(endpoint_attrs) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      model_attrs =
        model_attrs
        |> normalize_attrs(@model_attrs)
        |> Map.put(:last_synced_at, DateTime.utc_now(:second))

      model = update_model!(model, model_attrs)
      endpoints = replace_provider_endpoints!(model, endpoint_attrs)

      {:ok, %{model: model, provider_endpoints: endpoints}}
    end)
  end

  def mark_validated(model_or_id, attrs \\ %{}) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      if model.status == "validating" do
        now = DateTime.utc_now(:second)
        model_attrs = nested_attrs(attrs, :model_attrs, attrs)
        run_attrs = nested_attrs(attrs, :validation_run_attrs, %{})

        model_attrs =
          model_attrs
          |> normalize_attrs(@model_attrs)
          |> Map.merge(%{status: "validated", enabled: true, validated_at: now, disabled_at: nil})

        run_attrs =
          run_attrs
          |> normalize_attrs(@run_attrs)
          |> Map.merge(%{status: "validated", completed_at: now})

        model = update_model!(model, model_attrs)
        validation_run = update_latest_run(model, run_attrs)

        record_model_audit("system.openrouter_model.validation_succeeded", model, %{
          validation_run_id: validation_run && validation_run.id
        })

        {:ok, %{model: model, validation_run: validation_run}}
      else
        {:error, :not_validating}
      end
    end)
  end

  def mark_validation_failed(model_or_id, attrs \\ %{}) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      if model.status == "validating" do
        now = DateTime.utc_now(:second)

        status =
          if model.validation_attempt_count >= @max_validation_attempts,
            do: "discarded",
            else: "validation_failed"

        model_attrs = %{status: status, enabled: status != "discarded"}
        model = update_model!(model, model_attrs)

        run_attrs =
          attrs
          |> normalize_attrs(@run_attrs)
          |> Map.merge(%{status: status, completed_at: now})

        validation_run = update_latest_run(model, run_attrs)

        record_model_audit("system.openrouter_model.validation_failed", model, %{
          validation_run_id: validation_run && validation_run.id,
          failure_code: validation_run && validation_run.safe_failure_code,
          failed_status: validation_run && validation_run.status
        })

        {:ok, %{model: model, validation_run: validation_run}}
      else
        {:error, :not_validating}
      end
    end)
  end

  def disable_model(model_or_id) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      disabled =
        update_model!(model, %{
          status: "disabled",
          enabled: false,
          disabled_at: DateTime.utc_now(:second)
        })

      maybe_enqueue_route_cleanup(disabled)
      record_model_audit("system.openrouter_model.disable", disabled)

      {:ok, disabled}
    end)
  end

  def discard_model(model_or_id) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)
      discarded = discard_model!(model)
      maybe_enqueue_route_cleanup(discarded)
      record_model_audit("system.openrouter_model.discard", discarded)
      {:ok, discarded}
    end)
  end

  defp fetch_model(%OpenRouterModel{} = model), do: {:ok, model}
  defp fetch_model(id) when is_integer(id), do: fetch_model_by_id(id)
  defp fetch_model(model_id) when is_binary(model_id), do: fetch_model_by_model_id(model_id)
  defp fetch_model(_model_or_id), do: {:error, :not_found}

  defp fetch_model_by_id(id) do
    case Repo.get(OpenRouterModel, id) do
      %OpenRouterModel{} = model -> {:ok, model}
      nil -> {:error, :not_found}
    end
  end

  defp maybe_filter_status(query, nil), do: query
  defp maybe_filter_status(query, status), do: where(query, [model], model.status == ^status)

  defp maybe_enqueue_validation(%OpenRouterModel{} = model, true) do
    _ignored = enqueue_validation(model)
    :ok
  end

  defp maybe_enqueue_validation(_model, _enqueue_validation?), do: :ok

  defp maybe_enqueue_route_cleanup(%OpenRouterModel{} = model) do
    _ignored = OpenRouterRouteCleanupWorker.enqueue(OpenRouterModel.route_id(model))
    :ok
  end

  defp record_model_reorder_audit([]), do: :ok

  defp record_model_reorder_audit([first | _rest] = reordered) do
    record_model_audit("system.openrouter_model.reorder", first, %{
      route_count: length(reordered),
      first_model_id: first.model_id
    })
  end

  defp record_model_audit(action, %OpenRouterModel{} = model, metadata \\ %{}) do
    _ignored =
      Audit.create_event(%{
        action: action,
        target_type: "open_router_model",
        target_id: to_string(model.id),
        metadata:
          %{
            model_id: model.model_id,
            route_id: OpenRouterModel.route_id(model),
            status: model.status,
            enabled: model.enabled,
            attempt_count: model.validation_attempt_count
          }
          |> Map.merge(metadata)
      })

    :ok
  end

  defp ensure_retryable_for_enqueue(%OpenRouterModel{} = model) do
    if model.status in ["pending_validation", "validation_failed"] and
         model.validation_attempt_count < @max_validation_attempts do
      :ok
    else
      {:error, :not_retryable}
    end
  end

  defp next_catalog_position do
    max_position =
      OpenRouterModel
      |> select([model], max(model.catalog_position))
      |> Repo.one()

    (max_position || 0) + 1
  end

  defp locked_model!(model_or_id) do
    query =
      OpenRouterModel
      |> model_ref_filter(model_or_id)
      |> lock("FOR UPDATE")

    case Repo.one(query) do
      %OpenRouterModel{} = model -> model
      nil -> Repo.rollback(:not_found)
    end
  end

  defp model_ref_filter(query, %OpenRouterModel{id: id}),
    do: where(query, [model], model.id == ^id)

  defp model_ref_filter(query, id) when is_integer(id), do: where(query, [model], model.id == ^id)

  defp model_ref_filter(query, model_id) when is_binary(model_id) do
    model_id = OpenRouterModel.normalize_model_id(model_id)
    where(query, [model], model.model_id == ^model_id)
  end

  defp model_ref_filter(_query, _model_or_id), do: Repo.rollback(:not_found)

  defp update_model!(%OpenRouterModel{} = model, attrs) do
    case model |> OpenRouterModel.changeset(attrs) |> Repo.update() do
      {:ok, model} -> model
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp insert_validation_run!(attrs) do
    case %OpenRouterModelValidationRun{}
         |> OpenRouterModelValidationRun.changeset(attrs)
         |> Repo.insert() do
      {:ok, validation_run} -> validation_run
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp update_latest_run(%OpenRouterModel{} = model, attrs) do
    OpenRouterModelValidationRun
    |> where([run], run.open_router_model_id == ^model.id)
    |> order_by([run], desc: run.attempt_number, desc: run.id)
    |> limit(1)
    |> Repo.one()
    |> case do
      %OpenRouterModelValidationRun{} = run ->
        case run |> OpenRouterModelValidationRun.changeset(attrs) |> Repo.update() do
          {:ok, validation_run} -> validation_run
          {:error, changeset} -> Repo.rollback(changeset)
        end

      nil ->
        nil
    end
  end

  defp replace_provider_endpoints!(%OpenRouterModel{} = model, endpoint_attrs) do
    OpenRouterProviderEndpoint
    |> where([endpoint], endpoint.open_router_model_id == ^model.id)
    |> Repo.delete_all()

    Enum.map(endpoint_attrs, fn attrs ->
      attrs =
        attrs
        |> Map.new()
        |> Map.put(:open_router_model_id, model.id)

      case %OpenRouterProviderEndpoint{}
           |> OpenRouterProviderEndpoint.changeset(attrs)
           |> Repo.insert() do
        {:ok, endpoint} -> endpoint
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  defp discard_model!(%OpenRouterModel{} = model) do
    update_model!(model, %{status: "discarded", enabled: false})
  end

  defp resolve_order_refs(model_refs, models) do
    by_id = Map.new(models, &{&1.id, &1.id})
    by_model_id = Map.new(models, &{&1.model_id, &1.id})

    ids =
      Enum.map(model_refs, fn model_ref ->
        resolve_order_ref(model_ref, by_id, by_model_id)
      end)

    if Enum.any?(ids, &is_nil/1), do: {:error, :invalid_order}, else: {:ok, ids}
  end

  defp resolve_order_ref(%OpenRouterModel{id: id}, by_id, _by_model_id), do: Map.get(by_id, id)
  defp resolve_order_ref(id, by_id, _by_model_id) when is_integer(id), do: Map.get(by_id, id)

  defp resolve_order_ref(value, by_id, by_model_id) when is_binary(value) do
    case Integer.parse(value) do
      {id, ""} -> Map.get(by_id, id)
      _other -> Map.get(by_model_id, OpenRouterModel.normalize_model_id(value))
    end
  end

  defp resolve_order_ref(_model_ref, _by_id, _by_model_id), do: nil

  defp ensure_orderable_ids([], _current_ids), do: {:error, :invalid_order}

  defp ensure_orderable_ids(ids, current_ids) do
    cond do
      length(ids) != length(Enum.uniq(ids)) ->
        {:error, :invalid_order}

      Enum.any?(ids, &(&1 not in current_ids)) ->
        {:error, :invalid_order}

      true ->
        :ok
    end
  end

  defp unique_model_id_error?(changeset) do
    Enum.any?(changeset.errors, fn
      {:model_id, {_message, opts}} ->
        opts[:constraint] == :unique and
          opts[:constraint_name] == "open_router_models_model_id_index"

      _other ->
        false
    end)
  end

  defp transaction_result(fun) do
    case Repo.transaction(fun) do
      {:ok, {:ok, result}} -> {:ok, result}
      {:ok, {:error, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp normalize_attrs(attrs, allowed_fields) do
    allowed_field_names = Map.new(allowed_fields, &{Atom.to_string(&1), &1})

    attrs
    |> Map.new()
    |> Enum.reduce(%{}, fn {key, value}, acc ->
      case normalize_attr_key(key, allowed_fields, allowed_field_names) do
        nil -> acc
        field -> Map.put(acc, field, value)
      end
    end)
  end

  defp nested_attrs(attrs, key, default) do
    attrs = Map.new(attrs || %{})
    Map.get(attrs, key) || Map.get(attrs, Atom.to_string(key)) || default
  end

  defp attr_value(attrs, key, default) do
    attrs = Map.new(attrs || %{})
    Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))
  end

  defp normalize_attr_key(key, allowed_fields, _allowed_field_names) when is_atom(key) do
    if key in allowed_fields, do: key
  end

  defp normalize_attr_key(key, _allowed_fields, allowed_field_names) when is_binary(key) do
    Map.get(allowed_field_names, key)
  end

  defp normalize_attr_key(_key, _allowed_fields, _allowed_field_names), do: nil

  defp put_new_lazy(attrs, key, fun) do
    if Map.has_key?(attrs, key), do: attrs, else: Map.put(attrs, key, fun.())
  end
end
