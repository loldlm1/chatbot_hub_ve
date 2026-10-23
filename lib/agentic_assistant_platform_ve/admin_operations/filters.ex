defmodule AgenticAssistantPlatformVe.AdminOperations.Filters do
  @moduledoc "Bounded native conversation filters. Browser query parameters never select tenant ownership."
  defstruct date_from: nil,
            date_to: nil,
            session_public_id: nil,
            session_status: nil,
            outcome: nil,
            model: nil,
            sort: "recent",
            page: 1,
            page_size: 25

  @type t :: %__MODULE__{}
  @outcomes ~w(succeeded failed cancelled active unknown)
  @statuses ~w(active closed expired)
  @sorts ~w(recent oldest)

  def parse(params) when is_map(params) do
    params = Map.new(params, fn {k, v} -> {to_string(k), v} end)
    today = Date.utc_today()
    {from, errors} = date(params["from"], Date.add(today, -6), :from, %{})
    {to, errors} = date(params["to"], today, :to, errors)

    {from, to, errors} =
      if Date.diff(to, from) in 0..30,
        do: {from, to, errors},
        else:
          {Date.add(today, -6), today,
           Map.put(errors, :window, ["must be between 1 and 31 UTC days"])}

    {id, errors} = text(params["id"], 80, :id, errors)

    errors =
      if id && not Regex.match?(~r/^chat_sess_[A-Za-z0-9_-]+$/, id),
        do: Map.put(errors, :id, ["invalid public session ID"]),
        else: errors

    {model, errors} = text(params["model"], 160, :model, errors)
    {status, errors} = choice(params["status"], @statuses, nil, :status, errors)
    {outcome, errors} = choice(params["outcome"], @outcomes, nil, :outcome, errors)
    {sort, errors} = choice(params["sort"], @sorts, "recent", :sort, errors)
    {page, errors} = number(params["page"], 1, 10_000, 1, :page, errors)
    {size, errors} = number(params["page_size"], 1, 100, 25, :page_size, errors)

    errors =
      Enum.reduce(
        ~w(route phase diagnosis cursor min_tokens max_tokens min_cost_micros max_cost_micros),
        errors,
        fn key, acc ->
          if params[key] not in [nil, ""],
            do: Map.put(acc, :unsupported, ["Legacy diagnostic filters are unavailable"]),
            else: acc
        end
      )

    filters = %__MODULE__{
      date_from: from,
      date_to: to,
      session_public_id: id,
      session_status: status,
      model: model,
      outcome: outcome,
      sort: sort,
      page: page,
      page_size: size
    }

    if errors == %{}, do: {:ok, filters}, else: {:error, filters, errors}
  end

  def to_query_params(f) do
    %{
      "from" => f.date_from && Date.to_iso8601(f.date_from),
      "to" => f.date_to && Date.to_iso8601(f.date_to),
      "id" => f.session_public_id,
      "status" => f.session_status,
      "model" => f.model,
      "outcome" => f.outcome,
      "sort" => f.sort,
      "page" => f.page,
      "page_size" => f.page_size
    }
    |> Enum.reject(fn {_, v} -> is_nil(v) end)
    |> Map.new()
  end

  def active?(f), do: Enum.any?([f.session_public_id, f.session_status, f.model, f.outcome])
  def outcomes, do: @outcomes
  def session_statuses, do: @statuses
  def sorts, do: @sorts

  defp date(nil, default, _, errors), do: {default, errors}
  defp date("", default, _, errors), do: {default, errors}

  defp date(value, default, key, errors) do
    case is_binary(value) && Date.from_iso8601(value) do
      {:ok, day} -> {day, errors}
      _ -> {default, Map.put(errors, key, ["invalid UTC date"])}
    end
  end

  defp text(value, _, _, errors) when value in [nil, ""], do: {nil, errors}

  defp text(value, max, key, errors) when is_binary(value) do
    if String.valid?(value) and String.length(value) <= max and
         not String.contains?(value, ["\n", "\r", "\0"]),
       do: {String.trim(value), errors},
       else: {nil, Map.put(errors, key, ["invalid value"])}
  end

  defp text(_, _, key, errors), do: {nil, Map.put(errors, key, ["invalid value"])}
  defp choice(value, _, default, _, errors) when value in [nil, "", "all"], do: {default, errors}

  defp choice(value, choices, default, key, errors) do
    if value in choices,
      do: {value, errors},
      else: {default, Map.put(errors, key, ["unsupported value"])}
  end

  defp number(value, _, _, default, _, errors) when value in [nil, ""], do: {default, errors}

  defp number(value, min, max, default, key, errors) do
    parsed =
      if is_integer(value),
        do: {value, ""},
        else: if(is_binary(value), do: Integer.parse(value), else: :error)

    case parsed do
      {n, ""} when n >= min and n <= max -> {n, errors}
      _ -> {default, Map.put(errors, key, ["out of range"])}
    end
  end
end
