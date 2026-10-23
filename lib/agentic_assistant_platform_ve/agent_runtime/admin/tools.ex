defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Tools do
  @moduledoc "Application tools intersect the current native manifest, actor, store and root fence."
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.Admission

  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{
    Approvals,
    Authorization,
    MCPClient,
    ToolCatalog
  }

  alias BeamWeaver.Core.Tool

  def current(lease, opts \\ []) do
    with {:ok, run} <-
           Admission.with_lease(lease, fn run, _ ->
             unless run.profile == "admin" and run.purpose in ["chat", "child"],
               do: Repo.rollback(:admin_unavailable)

             run
           end),
         {:ok, authority} <- Authorization.for_run(run, opts),
         {:ok, catalog} <- ToolCatalog.discover(authority, opts),
         {:ok, run} <-
           Admission.with_lease(lease, fn run, _ ->
             root = Admission.get_locked!(lease.scope, run.root_id)

             unless root.admin_manifest_digest in [nil, catalog.digest],
               do: Repo.rollback(:tool_manifest_changed)

             unless run.admin_manifest_digest in [nil, catalog.digest],
               do: Repo.rollback(:tool_manifest_changed)

             Admission.update!(run, %{admin_manifest_digest: catalog.digest})
           end) do
      {:ok, run, authority, catalog}
    end
  end

  def authorize_call(lease, name, args, opts \\ []) do
    with {:ok, run, authority, catalog} <- current(lease, opts),
         true <- ToolCatalog.allowed?(catalog, name, args),
         true <- Authorization.permits?(authority, ToolCatalog.required_permissions(name)),
         true <- is_nil(run.parent_id) or ToolCatalog.read?(name) do
      {:ok, run, authority, catalog}
    else
      _ -> {:error, :native_tool_unavailable}
    end
  end

  def build(lease, opts \\ []) do
    with {:ok, run, _, catalog} <- current(lease, opts) do
      tools =
        for {name, schema} <- ToolCatalog.schemas(catalog, not is_nil(run.parent_id)) do
          {:ok, tool} =
            Tool.from_function(
              name: name,
              description: description(name),
              input_schema:
                if(name == "update_resource", do: write_schema(), else: read_schema(name, schema)),
              concurrent: false,
              max_result_chars: 16_000,
              handler: fn args, call_opts ->
                if name == "update_resource" do
                  Approvals.execute(lease, args, Keyword.get(call_opts, :tool_call_id), opts)
                else
                  with {:ok, _, authority, _} <- authorize_call(lease, name, args, opts),
                       {:ok, data} <-
                         MCPClient.call(authority, name, ToolCatalog.normalize(name, args), opts) do
                    if byte_size(Jason.encode!(data)) <= 16_000,
                      do: {:ok, data},
                      else: {:ok, %{"unavailable" => "result_too_large", "truncated" => true}}
                  end
                end
              end
            )

          tool
        end

      {:ok, tools}
    end
  end

  defp description("describe_resource"),
    do: "Describe currently authorized native commerce resources. Read only."

  defp description("get_resource"),
    do: "Read one currently authorized native commerce record by exact resource and ID."

  defp description("search_resources"),
    do: "Search authorized native commerce records with bounded filters and up to 25 results."

  defp description("describe_reporting"),
    do: "Describe reporting metrics and dimensions allowed by the current staff grant. Read only."

  defp description("query_report"),
    do:
      "Read an authorized report: at most 31 inclusive days and 100 rows; time_range uses preset or since/until ISO dates. Sort only requested metrics."

  defp description("update_resource"),
    do:
      "Change only a nondefault stock location admin_name. Requires an exact native preview and explicit staff approval. Also changes customer pickup labels."

  defp read_schema("search_resources", schema) do
    put_in(schema, ["properties", "sort"], %{
      "type" => "string",
      "description" =>
        "JSON:API sort fields separated by commas, descending with a minus prefix; for example -created_at,name."
    })
  end

  defp read_schema("query_report", schema) do
    schema
    |> put_in(["properties", "time_range"], %{
      "type" => "object",
      "description" =>
        "Either preset (today, yesterday, week_to_date, month_to_date, last_7_days, last_30_days, last_month) or since/until ISO dates spanning at most 31 inclusive days."
    })
    |> put_in(["properties", "sort"], %{
      "type" => "string",
      "description" => "One requested metric key, optionally prefixed by minus for descending."
    })
  end

  defp read_schema(_, schema), do: schema

  defp write_schema,
    do: %{
      "type" => "object",
      "additionalProperties" => false,
      "required" => ["resource", "id", "attributes"],
      "properties" => %{
        "resource" => %{"type" => "string", "enum" => ["stock_locations"]},
        "id" => %{"type" => "string"},
        "attributes" => %{
          "type" => "object",
          "required" => ["admin_name"],
          "additionalProperties" => false,
          "properties" => %{"admin_name" => %{"type" => ["string", "null"], "maxLength" => 200}}
        }
      }
    }
end
