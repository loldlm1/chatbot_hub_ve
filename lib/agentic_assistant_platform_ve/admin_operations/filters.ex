defmodule AgenticAssistantPlatformVe.AdminOperations.Filters do
  @moduledoc """
  Allowlisted query state shared by the admin operations read models.

  Free-form values are bounded and control characters are rejected before the
  values can reach a query or be serialized back into an admin URL.
  """

  defmodule Cursor do
    @moduledoc false

    @enforce_keys [:occurred_at, :id]
    defstruct [:occurred_at, :id]

    @type t :: %__MODULE__{occurred_at: DateTime.t(), id: pos_integer()}
  end

  @default_page_size 25
  @maximum_page_size 100
  @maximum_page 10_000
  @maximum_cursor_bytes 256
  @maximum_token_count 10_000_000
  @maximum_cost_micros 1_000_000_000

  @outcomes ~w(succeeded failed recovered active cancelled unknown)
  @session_statuses ~w(active closed expired)
  @phases ~w(
    compaction
    planner
    tool
    tool_orchestrator
    answer
    final_answer
    agent_memory
    memory_derivation
    memory_validation
    unknown
  )
  @sorts ~w(recent oldest latency_desc tokens_desc cost_desc)
  @evidence_levels ~w(summary diagnostics raw_safe)
  @diagnoses ~w(
    authorization_or_configuration
    provider_rate_limit
    provider_timeout
    provider_transport
    structured_contract
    grounding_validation
    route_exhausted
    tool_or_live_fact
    memory_or_context
    cancelled_or_superseded
    unknown
  )

  defstruct date_from: nil,
            date_to: nil,
            session_public_id: nil,
            session_status: nil,
            outcome: nil,
            phase: nil,
            route: nil,
            model: nil,
            diagnosis: nil,
            min_tokens: nil,
            max_tokens: nil,
            min_cost_micros: nil,
            max_cost_micros: nil,
            sort: "recent",
            cursor: nil,
            page: 1,
            page_size: @default_page_size,
            evidence_level: "summary",
            return_to: nil

  @type t :: %__MODULE__{
          date_from: Date.t() | nil,
          date_to: Date.t() | nil,
          session_public_id: String.t() | nil,
          session_status: String.t() | nil,
          outcome: String.t() | nil,
          phase: String.t() | nil,
          route: String.t() | nil,
          model: String.t() | nil,
          diagnosis: String.t() | nil,
          min_tokens: non_neg_integer() | nil,
          max_tokens: non_neg_integer() | nil,
          min_cost_micros: non_neg_integer() | nil,
          max_cost_micros: non_neg_integer() | nil,
          sort: String.t(),
          cursor: Cursor.t() | nil,
          page: pos_integer(),
          page_size: pos_integer(),
          evidence_level: String.t(),
          return_to: String.t() | nil
        }

  @spec parse(map()) :: {:ok, t()} | {:error, t(), %{atom() => [String.t()]}}
  def parse(params) when is_map(params) do
    params = stringify_keys(params)

    {date_from, errors} = parse_date(params["from"], :date_from, %{})
    {date_to, errors} = parse_date(params["to"], :date_to, errors)
    {session_public_id, errors} = parse_session_public_id(params["id"], errors)

    {session_status, errors} =
      parse_enum(params["status"], :session_status, @session_statuses, errors)

    {outcome, errors} = parse_enum(params["outcome"], :outcome, @outcomes, errors)
    {phase, errors} = parse_enum(params["phase"], :phase, @phases, errors)
    {route, errors} = parse_identifier(params["route"], :route, 220, errors)
    {model, errors} = parse_identifier(params["model"], :model, 160, errors)
    {diagnosis, errors} = parse_enum(params["diagnosis"], :diagnosis, @diagnoses, errors)

    {min_tokens, errors} =
      parse_integer(
        params["min_tokens"],
        :min_tokens,
        0,
        @maximum_token_count,
        nil,
        errors
      )

    {max_tokens, errors} =
      parse_integer(
        params["max_tokens"],
        :max_tokens,
        0,
        @maximum_token_count,
        nil,
        errors
      )

    {min_cost_micros, errors} =
      parse_integer(
        params["min_cost_micros"],
        :min_cost_micros,
        0,
        @maximum_cost_micros,
        nil,
        errors
      )

    {max_cost_micros, errors} =
      parse_integer(
        params["max_cost_micros"],
        :max_cost_micros,
        0,
        @maximum_cost_micros,
        nil,
        errors
      )

    {sort, errors} = parse_enum(params["sort"], :sort, @sorts, errors, "recent")

    {cursor, errors} = parse_cursor(params["cursor"], errors)
    {page, errors} = parse_integer(params["page"], :page, 1, @maximum_page, 1, errors)

    {page_size, errors} =
      parse_integer(
        params["page_size"],
        :page_size,
        1,
        @maximum_page_size,
        @default_page_size,
        errors
      )

    {evidence_level, errors} =
      parse_enum(
        params["evidence_level"],
        :evidence_level,
        @evidence_levels,
        errors,
        "summary"
      )

    {return_to, errors} = parse_return_to(params["return_to"], errors)
    errors = validate_date_range(date_from, date_to, errors)
    errors = validate_numeric_range(min_tokens, max_tokens, :max_tokens, errors)

    errors =
      validate_numeric_range(
        min_cost_micros,
        max_cost_micros,
        :max_cost_micros,
        errors
      )

    errors = validate_cursor_sort(cursor, sort, errors)

    filters = %__MODULE__{
      date_from: date_from,
      date_to: date_to,
      session_public_id: session_public_id,
      session_status: session_status,
      outcome: outcome,
      phase: phase,
      route: route,
      model: model,
      diagnosis: diagnosis,
      min_tokens: min_tokens,
      max_tokens: max_tokens,
      min_cost_micros: min_cost_micros,
      max_cost_micros: max_cost_micros,
      sort: sort,
      cursor: cursor,
      page: if(cursor, do: 1, else: page),
      page_size: page_size,
      evidence_level: evidence_level,
      return_to: return_to
    }

    if map_size(errors) == 0 do
      {:ok, filters}
    else
      {:error, filters, errors}
    end
  end

  @spec parse!(map()) :: t()
  def parse!(params) do
    case parse(params) do
      {:ok, filters} ->
        filters

      {:error, _filters, errors} ->
        raise ArgumentError, "invalid admin operations filters: #{inspect(errors)}"
    end
  end

  @spec active?(t()) :: boolean()
  def active?(%__MODULE__{} = filters) do
    Enum.any?([
      filters.date_from,
      filters.date_to,
      filters.session_public_id,
      filters.session_status,
      filters.outcome,
      filters.phase,
      filters.route,
      filters.model,
      filters.diagnosis,
      filters.min_tokens,
      filters.max_tokens,
      filters.min_cost_micros,
      filters.max_cost_micros
    ])
  end

  @spec attempt_filters?(t()) :: boolean()
  def attempt_filters?(%__MODULE__{} = filters) do
    Enum.any?([filters.phase, filters.route, filters.model, filters.diagnosis])
  end

  @spec to_query_params(t()) :: map()
  def to_query_params(%__MODULE__{} = filters) do
    %{}
    |> put_param("from", filters.date_from && Date.to_iso8601(filters.date_from))
    |> put_param("to", filters.date_to && Date.to_iso8601(filters.date_to))
    |> put_param("id", filters.session_public_id)
    |> put_param("status", filters.session_status)
    |> put_param("outcome", filters.outcome)
    |> put_param("phase", filters.phase)
    |> put_param("route", filters.route)
    |> put_param("model", filters.model)
    |> put_param("diagnosis", filters.diagnosis)
    |> put_param("min_tokens", filters.min_tokens)
    |> put_param("max_tokens", filters.max_tokens)
    |> put_param("min_cost_micros", filters.min_cost_micros)
    |> put_param("max_cost_micros", filters.max_cost_micros)
    |> put_param("sort", filters.sort)
    |> put_param("cursor", filters.cursor && encode_cursor(filters.cursor))
    |> put_param("page", filters.page)
    |> put_param("page_size", filters.page_size)
    |> put_param("evidence_level", filters.evidence_level)
    |> put_param("return_to", filters.return_to)
  end

  @spec encode_cursor(Cursor.t()) :: String.t()
  def encode_cursor(%Cursor{occurred_at: %DateTime{} = occurred_at, id: id})
      when is_integer(id) and id > 0 do
    occurred_at
    |> DateTime.to_iso8601()
    |> then(&"#{&1}|#{id}")
    |> Base.url_encode64(padding: false)
  end

  defp stringify_keys(params) do
    Map.new(params, fn
      {key, value} when is_atom(key) -> {Atom.to_string(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp parse_date(nil, _field, errors), do: {nil, errors}
  defp parse_date("", _field, errors), do: {nil, errors}

  defp parse_date(value, field, errors) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> {date, errors}
      {:error, _reason} -> {nil, add_error(errors, field, "must be an ISO 8601 date")}
    end
  end

  defp parse_date(_value, field, errors) do
    {nil, add_error(errors, field, "must be a string")}
  end

  defp parse_enum(value, field, allowed, errors, default \\ nil)
  defp parse_enum(nil, _field, _allowed, errors, default), do: {default, errors}
  defp parse_enum("", _field, _allowed, errors, default), do: {default, errors}

  defp parse_enum(value, field, allowed, errors, default) when is_binary(value) do
    normalized = String.downcase(String.trim(value))

    cond do
      normalized == "all" and is_nil(default) ->
        {nil, errors}

      normalized in allowed ->
        {normalized, errors}

      true ->
        {default, add_error(errors, field, "is not an allowed value")}
    end
  end

  defp parse_enum(_value, field, _allowed, errors, default) do
    {default, add_error(errors, field, "must be a string")}
  end

  defp parse_identifier(nil, _field, _maximum, errors), do: {nil, errors}
  defp parse_identifier("", _field, _maximum, errors), do: {nil, errors}

  defp parse_identifier(value, field, maximum, errors) when is_binary(value) do
    normalized = String.trim(value)

    cond do
      normalized == "" ->
        {nil, errors}

      not String.valid?(normalized) ->
        {nil, add_error(errors, field, "must be valid UTF-8")}

      byte_size(normalized) > maximum ->
        {nil, add_error(errors, field, "is too long")}

      Regex.match?(~r/[\x00-\x1F\x7F]/u, normalized) ->
        {nil, add_error(errors, field, "contains control characters")}

      true ->
        {normalized, errors}
    end
  end

  defp parse_identifier(_value, field, _maximum, errors) do
    {nil, add_error(errors, field, "must be a string")}
  end

  defp parse_session_public_id(nil, errors), do: {nil, errors}
  defp parse_session_public_id("", errors), do: {nil, errors}

  defp parse_session_public_id(value, errors) when is_binary(value) do
    normalized = String.trim(value)

    if Regex.match?(~r/^chat_sess_[A-Za-z0-9_-]+$/, normalized) and
         byte_size(normalized) <= 96 do
      {normalized, errors}
    else
      {nil, add_error(errors, :session_public_id, "must be a valid chat session public ID")}
    end
  end

  defp parse_session_public_id(_value, errors) do
    {nil, add_error(errors, :session_public_id, "must be a valid chat session public ID")}
  end

  defp parse_integer(nil, _field, _minimum, _maximum, default, errors),
    do: {default, errors}

  defp parse_integer("", _field, _minimum, _maximum, default, errors),
    do: {default, errors}

  defp parse_integer(value, field, minimum, maximum, default, errors) when is_integer(value) do
    validate_integer(value, field, minimum, maximum, default, errors)
  end

  defp parse_integer(value, field, minimum, maximum, default, errors) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> validate_integer(integer, field, minimum, maximum, default, errors)
      _other -> {default, add_error(errors, field, "must be an integer")}
    end
  end

  defp parse_integer(_value, field, _minimum, _maximum, default, errors) do
    {default, add_error(errors, field, "must be an integer")}
  end

  defp validate_integer(value, field, minimum, maximum, default, errors)
       when value < minimum or value > maximum do
    {default, add_error(errors, field, "must be between #{minimum} and #{maximum}")}
  end

  defp validate_integer(value, _field, _minimum, _maximum, _default, errors),
    do: {value, errors}

  defp parse_cursor(nil, errors), do: {nil, errors}
  defp parse_cursor("", errors), do: {nil, errors}

  defp parse_cursor(value, errors)
       when is_binary(value) and byte_size(value) <= @maximum_cursor_bytes do
    with {:ok, decoded} <- Base.url_decode64(value, padding: false),
         [occurred_at, id] <- String.split(decoded, "|", parts: 2),
         {:ok, occurred_at, _offset} <- DateTime.from_iso8601(occurred_at),
         {id, ""} when id > 0 <- Integer.parse(id) do
      {%Cursor{occurred_at: DateTime.shift_zone!(occurred_at, "Etc/UTC"), id: id}, errors}
    else
      _other -> {nil, add_error(errors, :cursor, "is invalid or expired")}
    end
  end

  defp parse_cursor(_value, errors) do
    {nil, add_error(errors, :cursor, "is invalid or expired")}
  end

  defp parse_return_to(nil, errors), do: {nil, errors}
  defp parse_return_to("", errors), do: {nil, errors}

  defp parse_return_to(value, errors) when is_binary(value) and byte_size(value) <= 1_024 do
    if internal_admin_path?(value) do
      {value, errors}
    else
      {nil, add_error(errors, :return_to, "must be an internal admin path")}
    end
  end

  defp parse_return_to(_value, errors) do
    {nil, add_error(errors, :return_to, "must be an internal admin path")}
  end

  defp internal_admin_path?(value) do
    decoded = URI.decode(value)
    uri = URI.parse(decoded)
    path = uri.path || ""

    uri.scheme == nil and uri.host == nil and uri.userinfo == nil and uri.fragment == nil and
      not String.starts_with?(decoded, "//") and not String.contains?(decoded, "\\") and
      not Regex.match?(~r/[\x00-\x1F\x7F]/u, decoded) and
      (path == "/admin" or String.starts_with?(path, "/admin/"))
  rescue
    ArgumentError -> false
  end

  defp validate_date_range(%Date{} = date_from, %Date{} = date_to, errors) do
    if Date.compare(date_from, date_to) == :gt do
      add_error(errors, :date_to, "must be on or after the start date")
    else
      errors
    end
  end

  defp validate_date_range(_date_from, _date_to, errors), do: errors

  defp validate_numeric_range(minimum, maximum, field, errors)
       when is_integer(minimum) and is_integer(maximum) and minimum > maximum do
    add_error(errors, field, "must be greater than or equal to the minimum")
  end

  defp validate_numeric_range(_minimum, _maximum, _field, errors), do: errors

  defp validate_cursor_sort(%Cursor{}, sort, errors) when sort not in ["recent", "oldest"] do
    add_error(errors, :cursor, "is only supported with chronological sorting")
  end

  defp validate_cursor_sort(_cursor, _sort, errors), do: errors

  defp add_error(errors, field, message) do
    Map.update(errors, field, [message], &[message | &1])
  end

  defp put_param(params, _key, nil), do: params
  defp put_param(params, key, value), do: Map.put(params, key, to_string(value))
end
