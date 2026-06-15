defmodule AgenticAssistantPlatformVe.AdminOperations.OperationsOverview.Filters do
  @moduledoc """
  Bounded, URL-safe filter state for the global operations overview.
  """

  @health_values ~w(healthy attention critical unknown)
  @recovery_values ~w(recovered unrecovered mixed no_failures)
  @default_window_days 7
  @maximum_window_days 31

  defstruct date_from: nil,
            date_to: nil,
            health: nil,
            recovery: nil,
            tenant_id: nil,
            custom_window?: false

  @type t :: %__MODULE__{
          date_from: Date.t(),
          date_to: Date.t(),
          health: String.t() | nil,
          recovery: String.t() | nil,
          tenant_id: pos_integer() | nil,
          custom_window?: boolean()
        }

  @spec default(Date.t()) :: t()
  def default(today \\ Date.utc_today()) do
    %__MODULE__{
      date_from: Date.add(today, -(@default_window_days - 1)),
      date_to: today
    }
  end

  @spec parse(map(), keyword()) :: {:ok, t()} | {:error, t(), %{atom() => [String.t()]}}
  def parse(params, opts \\ []) when is_map(params) do
    params = stringify_keys(params)
    today = Keyword.get(opts, :today, Date.utc_today())
    defaults = default(today)
    custom_window? = present?(params["from"]) or present?(params["to"])

    {date_from, errors} = parse_date(params["from"], :date_from, defaults.date_from, %{})
    {date_to, errors} = parse_date(params["to"], :date_to, defaults.date_to, errors)
    {health, errors} = parse_enum(params["health"], :health, @health_values, errors)
    {recovery, errors} = parse_enum(params["recovery"], :recovery, @recovery_values, errors)
    {tenant_id, errors} = parse_tenant_id(params["tenant"], errors)

    {date_from, date_to, errors} =
      validate_window(date_from, date_to, defaults, errors)

    filters = %__MODULE__{
      date_from: date_from,
      date_to: date_to,
      health: health,
      recovery: recovery,
      tenant_id: tenant_id,
      custom_window?: custom_window?
    }

    if map_size(errors) == 0 do
      {:ok, filters}
    else
      {:error, filters, errors}
    end
  end

  @spec active?(t()) :: boolean()
  def active?(%__MODULE__{} = filters) do
    filters.custom_window? or
      Enum.any?([filters.health, filters.recovery, filters.tenant_id])
  end

  @spec to_query_params(t()) :: map()
  def to_query_params(%__MODULE__{} = filters) do
    %{
      "from" => Date.to_iso8601(filters.date_from),
      "to" => Date.to_iso8601(filters.date_to)
    }
    |> put_param("health", filters.health)
    |> put_param("recovery", filters.recovery)
    |> put_param("tenant", filters.tenant_id)
  end

  def health_values, do: @health_values
  def recovery_values, do: @recovery_values
  def maximum_window_days, do: @maximum_window_days

  defp stringify_keys(params) do
    Map.new(params, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp parse_date(nil, _field, default, errors), do: {default, errors}
  defp parse_date("", _field, default, errors), do: {default, errors}

  defp parse_date(value, field, default, errors) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {date, errors}
      {:error, _reason} -> {default, add_error(errors, field, "must be an ISO 8601 date")}
    end
  end

  defp parse_date(_value, field, default, errors) do
    {default, add_error(errors, field, "must be a string")}
  end

  defp parse_enum(nil, _field, _allowed, errors), do: {nil, errors}
  defp parse_enum("", _field, _allowed, errors), do: {nil, errors}

  defp parse_enum(value, field, allowed, errors) when is_binary(value) do
    normalized = value |> String.trim() |> String.downcase()

    cond do
      normalized == "all" -> {nil, errors}
      normalized in allowed -> {normalized, errors}
      true -> {nil, add_error(errors, field, "is not an allowed value")}
    end
  end

  defp parse_enum(_value, field, _allowed, errors) do
    {nil, add_error(errors, field, "must be a string")}
  end

  defp parse_tenant_id(nil, errors), do: {nil, errors}
  defp parse_tenant_id("", errors), do: {nil, errors}
  defp parse_tenant_id("all", errors), do: {nil, errors}

  defp parse_tenant_id(value, errors) when is_integer(value) and value > 0,
    do: {value, errors}

  defp parse_tenant_id(value, errors) when is_binary(value) do
    case Integer.parse(value) do
      {tenant_id, ""} when tenant_id > 0 -> {tenant_id, errors}
      _other -> {nil, add_error(errors, :tenant_id, "must be a positive integer")}
    end
  end

  defp parse_tenant_id(_value, errors) do
    {nil, add_error(errors, :tenant_id, "must be a positive integer")}
  end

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

  defp put_param(params, _key, nil), do: params
  defp put_param(params, key, value), do: Map.put(params, key, to_string(value))

  defp add_error(errors, field, message),
    do: Map.update(errors, field, [message], &[message | &1])

  defp present?(value), do: is_binary(value) and String.trim(value) != ""
end
