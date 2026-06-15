defmodule AgenticAssistantPlatformVe.Usage.Analytics.Filters do
  @moduledoc """
  Bounded, URL-safe filter state for global and tenant LLM analytics.

  Tenant workspaces pass `tenant_scope:` so a query parameter can never replace
  the scope established by the canonical tenant route.
  """

  @default_window_days 7
  @maximum_window_days 31
  @outcomes ~w(succeeded failed retrying started)
  @diagnoses ~w(
    authorization_or_configuration
    provider_rate_limit
    provider_timeout
    provider_transport
    structured_contract
    grounding_validation
    capability_gap_routing
    non_repairable_grounding
    retry_economics_stop
    final_answer_fallback_recovered
    route_exhausted
    tool_or_live_fact
    memory_or_context
    cancelled_or_superseded
    workflow_step_failed
    unknown
  )

  defstruct date_from: nil,
            date_to: nil,
            tenant_id: nil,
            phase: nil,
            model: nil,
            route: nil,
            outcome: nil,
            diagnosis: nil,
            custom_window?: false,
            fixed_tenant?: false

  @type t :: %__MODULE__{
          date_from: Date.t(),
          date_to: Date.t(),
          tenant_id: pos_integer() | nil,
          phase: String.t() | nil,
          model: String.t() | nil,
          route: String.t() | nil,
          outcome: String.t() | nil,
          diagnosis: String.t() | nil,
          custom_window?: boolean(),
          fixed_tenant?: boolean()
        }

  @spec default(Date.t(), keyword()) :: t()
  def default(today \\ Date.utc_today(), opts \\ []) do
    tenant_id = Keyword.get(opts, :tenant_scope)

    %__MODULE__{
      date_from: Date.add(today, -(@default_window_days - 1)),
      date_to: today,
      tenant_id: tenant_id,
      fixed_tenant?: is_integer(tenant_id)
    }
  end

  @spec parse(map(), keyword()) :: {:ok, t()} | {:error, t(), %{atom() => [String.t()]}}
  def parse(params, opts \\ []) when is_map(params) do
    params = stringify_keys(params)
    today = Keyword.get(opts, :today, Date.utc_today())
    tenant_scope = Keyword.get(opts, :tenant_scope)
    defaults = default(today, tenant_scope: tenant_scope)
    custom_window? = present?(params["from"]) or present?(params["to"])

    {date_from, errors} = parse_date(params["from"], :date_from, defaults.date_from, %{})
    {date_to, errors} = parse_date(params["to"], :date_to, defaults.date_to, errors)
    {date_from, date_to, errors} = validate_window(date_from, date_to, defaults, errors)
    {tenant_id, errors} = parse_tenant(params["tenant"], tenant_scope, errors)
    {phase, errors} = parse_text(params["phase"], :phase, 80, errors)
    {model, errors} = parse_text(params["model"], :model, 160, errors)
    {route, errors} = parse_text(params["route"], :route, 220, errors)
    {outcome, errors} = parse_enum(params["outcome"], :outcome, @outcomes, errors)
    {diagnosis, errors} = parse_enum(params["diagnosis"], :diagnosis, @diagnoses, errors)

    filters = %__MODULE__{
      date_from: date_from,
      date_to: date_to,
      tenant_id: tenant_id,
      phase: phase,
      model: model,
      route: route,
      outcome: outcome,
      diagnosis: diagnosis,
      custom_window?: custom_window?,
      fixed_tenant?: is_integer(tenant_scope)
    }

    if map_size(errors) == 0, do: {:ok, filters}, else: {:error, filters, errors}
  end

  @spec to_query_params(t()) :: map()
  def to_query_params(%__MODULE__{} = filters) do
    %{
      "from" => Date.to_iso8601(filters.date_from),
      "to" => Date.to_iso8601(filters.date_to)
    }
    |> maybe_put("tenant", if(filters.fixed_tenant?, do: nil, else: filters.tenant_id))
    |> maybe_put("phase", filters.phase)
    |> maybe_put("model", filters.model)
    |> maybe_put("route", filters.route)
    |> maybe_put("outcome", filters.outcome)
    |> maybe_put("diagnosis", filters.diagnosis)
  end

  @spec active?(t()) :: boolean()
  def active?(%__MODULE__{} = filters) do
    filters.custom_window? or
      Enum.any?([
        if(filters.fixed_tenant?, do: nil, else: filters.tenant_id),
        filters.phase,
        filters.model,
        filters.route,
        filters.outcome,
        filters.diagnosis
      ])
  end

  def outcomes, do: @outcomes
  def diagnoses, do: @diagnoses
  def maximum_window_days, do: @maximum_window_days

  defp parse_tenant(_value, tenant_scope, errors) when is_integer(tenant_scope),
    do: {tenant_scope, errors}

  defp parse_tenant(value, nil, errors), do: parse_positive_integer(value, :tenant_id, errors)

  defp parse_positive_integer(nil, _field, errors), do: {nil, errors}
  defp parse_positive_integer("", _field, errors), do: {nil, errors}
  defp parse_positive_integer("all", _field, errors), do: {nil, errors}

  defp parse_positive_integer(value, _field, errors) when is_integer(value) and value > 0,
    do: {value, errors}

  defp parse_positive_integer(value, field, errors) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> {integer, errors}
      _other -> {nil, add_error(errors, field, "must be a positive integer")}
    end
  end

  defp parse_positive_integer(_value, field, errors),
    do: {nil, add_error(errors, field, "must be a positive integer")}

  defp parse_date(nil, _field, default, errors), do: {default, errors}
  defp parse_date("", _field, default, errors), do: {default, errors}

  defp parse_date(value, field, default, errors) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {date, errors}
      {:error, _reason} -> {default, add_error(errors, field, "must be an ISO 8601 date")}
    end
  end

  defp parse_date(_value, field, default, errors),
    do: {default, add_error(errors, field, "must be a string")}

  defp parse_text(nil, _field, _maximum, errors), do: {nil, errors}
  defp parse_text("", _field, _maximum, errors), do: {nil, errors}

  defp parse_text(value, field, maximum, errors) when is_binary(value) do
    value = String.trim(value)

    cond do
      value == "" ->
        {nil, errors}

      String.length(value) > maximum ->
        {nil, add_error(errors, field, "is too long")}

      String.contains?(value, ["\n", "\r", "\0"]) ->
        {nil, add_error(errors, field, "contains unsupported characters")}

      true ->
        {value, errors}
    end
  end

  defp parse_text(_value, field, _maximum, errors),
    do: {nil, add_error(errors, field, "must be a string")}

  defp parse_enum(nil, _field, _allowed, errors), do: {nil, errors}
  defp parse_enum("", _field, _allowed, errors), do: {nil, errors}
  defp parse_enum("all", _field, _allowed, errors), do: {nil, errors}

  defp parse_enum(value, field, allowed, errors) when is_binary(value) do
    normalized = value |> String.trim() |> String.downcase()

    if normalized in allowed,
      do: {normalized, errors},
      else: {nil, add_error(errors, field, "is not an allowed value")}
  end

  defp parse_enum(_value, field, _allowed, errors),
    do: {nil, add_error(errors, field, "must be a string")}

  defp validate_window(date_from, date_to, defaults, errors) do
    days = Date.diff(date_to, date_from) + 1

    cond do
      Date.compare(date_from, date_to) == :gt ->
        {defaults.date_from, defaults.date_to,
         add_error(errors, :date_to, "must be on or after the start date")}

      days > @maximum_window_days ->
        {defaults.date_from, defaults.date_to,
         add_error(errors, :date_to, "window cannot exceed #{@maximum_window_days} days")}

      true ->
        {date_from, date_to, errors}
    end
  end

  defp stringify_keys(params) do
    Map.new(params, fn {key, value} -> {to_string(key), value} end)
  end

  defp maybe_put(params, _key, nil), do: params
  defp maybe_put(params, key, value), do: Map.put(params, key, to_string(value))

  defp add_error(errors, field, message),
    do: Map.update(errors, field, [message], &[message | &1])

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
