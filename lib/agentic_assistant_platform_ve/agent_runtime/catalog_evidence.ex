defmodule AgenticAssistantPlatformVe.AgentRuntime.CatalogEvidence.Row do
  @moduledoc false
  use Ecto.Schema
  @primary_key {:reference, Ecto.UUID, autogenerate: false}
  schema "agent_catalog_evidence" do
    field :run_id, Ecto.UUID
    field :source_tenant_id, :integer
    field :product_id, :integer
    field :citation, :map, redact: true
    field :expires_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec, updated_at: false)
  end
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.CatalogEvidence do
  @moduledoc "Bounded server-held catalog snapshots; model references never supply cards or authority."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, ExecutionContext}
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.RAG.{Citation, Context, Query}
  alias __MODULE__.Row

  @citation_fields Map.keys(Map.from_struct(%Citation{key: "", title: ""}))
  @model_fields ~w(title description_excerpt source_label currency price reference_currency reference_price in_stock available purchasable)

  def capture(lease, %Context{} = context) do
    Admission.with_lease(lease, fn run, now ->
      current = ExecutionContext.load!(run, now)

      unless run.profile == "storefront" and run.purpose == "chat" and
               length(context.results) <= 5 and
               length(context.results) == length(context.citations) and
               Enum.all?(context.results, &(&1.product.tenant_id in current.allowed_tenant_ids)),
             do: Repo.rollback(:evidence_scope_unavailable)

      products =
        Enum.zip(context.results, context.citations)
        |> Enum.map(fn {result, citation} ->
          base_snapshot =
            citation
            |> Map.from_struct()
            |> Map.put(:key, nil)
            |> scrub()
            |> Map.put("_retrieval_mode", context.retrieval_mode)
            |> Map.put("_live_facts_status", context.live_facts_status)
            |> Map.put("_trace_public_id", context.trace_public_id)

          rows =
            Repo.all(
              from(e in Row, where: e.run_id == ^run.id and e.product_id == ^result.product.id),
              log: false
            )

          row = Enum.find(rows, &(Map.put(&1.citation, "key", nil) == base_snapshot))
          reference = if row, do: row.reference, else: Ecto.UUID.generate()
          snapshot = Map.put(base_snapshot, "key", reference)
          unless byte_size(Jason.encode!(snapshot)) <= 16_384, do: Repo.rollback(:evidence_limit)

          unless row do
            if Repo.aggregate(from(e in Row, where: e.run_id == ^run.id), :count, log: false) >=
                 40,
               do: Repo.rollback(:evidence_limit)

            Repo.insert!(
              %Row{
                reference: reference,
                run_id: run.id,
                source_tenant_id: result.product.tenant_id,
                product_id: result.product.id,
                citation: snapshot,
                expires_at: DateTime.add(now, 2_592_000, :second)
              },
              log: false
            )
          end

          snapshot |> Map.take(@model_fields) |> Map.put("reference", reference)
        end)

      # Keep returned tool content small enough for the storefront context envelope.
      Enum.reduce(products, %{"products" => []}, fn product, acc ->
        candidate = Map.update!(acc, "products", &(&1 ++ [product]))
        if byte_size(Jason.encode!(candidate)) <= 3_072, do: candidate, else: acc
      end)
    end)
  end

  def context(lease) do
    Admission.with_lease(lease, fn run, now ->
      current = ExecutionContext.load!(run, now)

      rows =
        Repo.all(
          from(e in Row,
            where:
              e.run_id == ^run.id and e.source_tenant_id in ^current.allowed_tenant_ids and
                e.expires_at > ^now,
            order_by: [asc: e.inserted_at, asc: e.reference],
            limit: 40
          ),
          log: false
        )

      citations =
        Enum.map(rows, fn row ->
          values = Map.new(@citation_fields, &{&1, row.citation[Atom.to_string(&1)]})
          struct!(Citation, values)
        end)

      {:ok, query} = Query.new(current.scope, "catalog evidence", top_k: 5)

      latest =
        case List.last(rows) do
          nil -> %{}
          row -> row.citation
        end

      %Context{
        query: query,
        results: [],
        citations: citations,
        retrieval_mode: latest["_retrieval_mode"] || "none",
        live_facts_status: latest["_live_facts_status"] || "skipped",
        trace_public_id: latest["_trace_public_id"],
        metadata: %{}
      }
    end)
  end

  defp scrub(map) do
    Map.new(map, fn {key, value} ->
      value =
        case value do
          %Decimal{} ->
            Decimal.to_string(value, :normal)

          value when is_binary(value) ->
            if key in [:title, :description_excerpt, :store_name, :source_label] do
              {safe, _} = Redactor.redact(value)
              String.slice(safe, 0, 500)
            else
              value
            end

          value when is_nil(value) or is_boolean(value) or is_integer(value) ->
            value

          _ ->
            nil
        end

      {Atom.to_string(key), value}
    end)
  end
end
