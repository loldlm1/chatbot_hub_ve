defmodule ChatbotHubVe.LLM.OpenRouterCatalog do
  @moduledoc """
  Platform-level OpenRouter model catalog.

  Only validated and enabled records are tenant-selectable. This context does
  not change runtime routing yet; static routing remains active until the later
  Phase 46 route-catalog sprint.
  """

  import Ecto.Query

  alias ChatbotHubVe.LLM.OpenRouterModel
  alias ChatbotHubVe.LLM.OpenRouterModelValidationRun
  alias ChatbotHubVe.Repo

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

  def fetch_model_by_model_id(model_id) when is_binary(model_id) do
    model_id = OpenRouterModel.normalize_model_id(model_id)

    case Repo.get_by(OpenRouterModel, model_id: model_id) do
      %OpenRouterModel{} = model -> {:ok, model}
      nil -> {:error, :not_found}
    end
  end

  def fetch_model_by_model_id(_model_id), do: {:error, :not_found}

  def add_model(model_id, attrs \\ %{})

  def add_model(model_id, attrs) when is_binary(model_id) do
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

          {:ok, %{model: model, validation_run: validation_run}}

        model.status in ["pending_validation", "validation_failed"] ->
          {:ok, %{model: discard_model!(model), validation_run: nil}}

        true ->
          {:error, :not_retryable}
      end
    end)
  end

  def retry_validation(model_or_id), do: start_validation(model_or_id)

  def mark_validated(model_or_id, attrs \\ %{}) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      if model.status == "validating" do
        now = DateTime.utc_now(:second)

        attrs =
          attrs
          |> normalize_attrs(@model_attrs)
          |> Map.merge(%{status: "validated", enabled: true, validated_at: now, disabled_at: nil})

        model = update_model!(model, attrs)
        validation_run = update_latest_run(model, %{status: "validated", completed_at: now})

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

        {:ok, %{model: model, validation_run: validation_run}}
      else
        {:error, :not_validating}
      end
    end)
  end

  def disable_model(model_or_id) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)

      {:ok,
       update_model!(model, %{
         status: "disabled",
         enabled: false,
         disabled_at: DateTime.utc_now(:second)
       })}
    end)
  end

  def discard_model(model_or_id) do
    transaction_result(fn ->
      model = locked_model!(model_or_id)
      {:ok, discard_model!(model)}
    end)
  end

  defp maybe_filter_status(query, nil), do: query
  defp maybe_filter_status(query, status), do: where(query, [model], model.status == ^status)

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

  defp discard_model!(%OpenRouterModel{} = model) do
    update_model!(model, %{status: "discarded", enabled: false})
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
