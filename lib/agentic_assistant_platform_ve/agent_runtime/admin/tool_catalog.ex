defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.ToolCatalog do
  @moduledoc "Fixed operation policy over an actor-specific hashed native MCP manifest."
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.MCPClient
  @reads ~w(describe_resource get_resource search_resources describe_reporting query_report)
  @known @reads ++ ["update_resource"]
  defstruct [:digest, schemas: %{}]

  def discover(authority, opts \\ []) do
    with {:ok, result} <- MCPClient.discover(authority, opts), do: from_manifest(result)
  end

  def from_manifest(%{"tools" => tools} = manifest)
      when is_list(tools) and length(tools) in 1..200 do
    with true <- manifest["nextCursor"] in [nil, ""],
         true <- Enum.all?(tools, &(is_map(&1) and is_binary(&1["name"]))),
         true <- Enum.uniq_by(tools, & &1["name"]) == tools,
         selected <- Enum.filter(tools, &(&1["name"] in @known)),
         true <- selected != [] and Enum.all?(selected, &valid_schema?/1) do
      schemas = Map.new(selected, &{&1["name"], &1["inputSchema"]})

      digest =
        :crypto.hash(:sha256, Jason.encode!(canonical(schemas))) |> Base.encode16(case: :lower)

      {:ok, %__MODULE__{schemas: schemas, digest: digest}}
    else
      _ -> {:error, :invalid_tool_manifest}
    end
  end

  def from_manifest(_), do: {:error, :invalid_tool_manifest}

  def allowed?(%__MODULE__{schemas: schemas}, name, arguments) do
    Map.has_key?(schemas, name) and valid_arguments?(name, arguments)
  end

  def read?(name), do: name in @reads

  def required_permissions(name) when name in ["describe_reporting", "query_report"],
    do: ["read_reports"]

  def required_permissions(_), do: []

  def normalize("query_report", args),
    do: Map.put_new(args, "time_range", %{"preset" => "last_30_days"}) |> Map.put_new("limit", 50)

  def normalize(_, args), do: args

  def valid_arguments?(
        "update_resource",
        %{
          "resource" => "stock_locations",
          "id" => id,
          "attributes" => %{"admin_name" => label} = attributes
        } = arguments
      ) do
    map_size(arguments) == 3 and map_size(attributes) == 1 and is_binary(id) and
      Regex.match?(~r/\Asloc_[a-zA-Z0-9]{1,64}\z/, id) and
      (is_nil(label) or (is_binary(label) and String.valid?(label) and byte_size(label) <= 200))
  end

  def valid_arguments?(name, arguments) when name in @reads and is_map(arguments) do
    resource = arguments["resource"]

    cond do
      name == "describe_reporting" ->
        map_size(arguments) == 0

      name == "query_report" ->
        report?(arguments)

      name == "describe_resource" ->
        Map.keys(arguments) -- ["resource"] == [] and (is_nil(resource) or resource?(resource))

      name == "get_resource" ->
        Map.keys(arguments) -- ["resource", "id", "expand"] == [] and resource?(resource) and
          identifier?(arguments["id"]) and expand?(arguments["expand"])

      name == "search_resources" ->
        Map.keys(arguments) -- ["resource", "filters", "sort", "limit"] == [] and
          resource?(resource) and filters?(arguments["filters"]) and sort?(arguments["sort"]) and
          (is_nil(arguments["limit"]) or
             (is_integer(arguments["limit"]) and arguments["limit"] in 1..25))
    end
  end

  def valid_arguments?(_, _), do: false

  def schemas(catalog, read_only?) do
    Enum.filter(catalog.schemas, fn {name, _} -> not read_only? or read?(name) end)
  end

  defp valid_schema?(%{
         "inputSchema" => %{"type" => "object", "properties" => properties} = schema
       })
       when is_map(properties),
       do: is_list(schema["required"] || []) and byte_size(Jason.encode!(schema)) <= 32_768

  defp valid_schema?(_), do: false

  defp identifier?(id),
    do: is_binary(id) and byte_size(id) in 1..128 and Regex.match?(~r/\A[A-Za-z0-9_-]+\z/, id)

  defp expand?(nil), do: true

  defp expand?(items) when is_list(items) and length(items) <= 5,
    do: Enum.all?(items, &identifier?/1)

  defp expand?(_), do: false
  defp filters?(nil), do: true

  defp filters?(filters) when is_map(filters) and map_size(filters) <= 10,
    do:
      Enum.all?(filters, fn {key, value} ->
        identifier?(key) and
          (is_boolean(value) or is_number(value) or is_nil(value) or
             (is_binary(value) and byte_size(value) <= 200))
      end)

  defp filters?(_), do: false
  defp sort?(nil), do: true

  defp sort?(value),
    do:
      is_binary(value) and byte_size(value) <= 100 and
        Regex.match?(~r/\A-?[a-z_]+(?:,-?[a-z_]+){0,2}\z/, value)

  defp resource?(value),
    do:
      is_binary(value) and byte_size(value) in 1..100 and
        Regex.match?(~r/\A[a-z][a-z0-9_]*\z/, value)

  defp report?(args) do
    Map.keys(args) -- ~w(metrics dimensions time_range filters sort limit currency) == [] and
      members?(args["metrics"], 1, 10) and members?(args["dimensions"] || [], 0, 5) and
      range?(args["time_range"]) and report_filters?(args["filters"]) and
      (is_nil(args["limit"]) or (is_integer(args["limit"]) and args["limit"] in 1..100)) and
      (is_nil(args["currency"]) or
         (is_binary(args["currency"]) and Regex.match?(~r/\A[A-Z]{3}\z/, args["currency"]))) and
      (is_nil(args["sort"]) or
         (is_binary(args["sort"]) and String.trim_leading(args["sort"], "-") in args["metrics"]))
  end

  defp members?(values, min, max) when is_list(values),
    do: length(values) in min..max and Enum.all?(values, &resource?/1)

  defp members?(_, _, _), do: false
  defp range?(nil), do: true

  defp range?(%{"preset" => preset} = range),
    do:
      map_size(range) == 1 and
        preset in ~w(today yesterday week_to_date month_to_date last_7_days last_30_days last_month)

  defp range?(%{"since" => first, "until" => last} = range)
       when is_binary(first) and is_binary(last) do
    with true <- map_size(range) == 2,
         {:ok, a} <- Date.from_iso8601(first),
         {:ok, b} <- Date.from_iso8601(last),
         do: Date.diff(b, a) in 0..30,
         else: (_ -> false)
  end

  defp range?(_), do: false
  defp report_filters?(nil), do: true

  defp report_filters?(values) when is_list(values) and length(values) <= 5 do
    Enum.all?(values, fn filter ->
      is_map(filter) and Map.keys(filter) -- ~w(dimension op value) == [] and
        resource?(filter["dimension"]) and filter["op"] in ["eq", "in"] and
        filter_value?(filter["value"])
    end)
  end

  defp report_filters?(_), do: false

  defp filter_value?(value) when is_list(value) and length(value) <= 20,
    do: Enum.all?(value, &scalar?/1)

  defp filter_value?(value), do: scalar?(value)

  defp scalar?(value),
    do: is_number(value) or is_boolean(value) or (is_binary(value) and byte_size(value) <= 200)

  defp canonical(value) when is_map(value),
    do: [
      "object",
      value
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {key, nested} -> [key, canonical(nested)] end)
    ]

  defp canonical(value) when is_list(value), do: ["array", Enum.map(value, &canonical/1)]
  defp canonical(value), do: value
end
