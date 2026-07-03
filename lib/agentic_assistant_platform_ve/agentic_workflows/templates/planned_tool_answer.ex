defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Templates.PlannedToolAnswer do
  @moduledoc """
  App-managed source bundle for the current `planned_tool_answer` workflow.

  The docs fixture remains an example artifact. This module turns it into the
  controlled runtime-safe template used by Phase 67 bootstrap code.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.SchemaDefinition

  @workflow_key "planned_tool_answer"
  @compiler %{
    "name" => "phase_67_template_bootstrap",
    "version" => "phase_67",
    "contract_version" => "phase_67"
  }
  @mermaid_path Path.expand(
                  "../../../../docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd",
                  __DIR__
                )
  @sidecar_path Path.expand(
                  "../../../../docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json",
                  __DIR__
                )
  @validation_report_path Path.expand(
                            "../../../../docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json",
                            __DIR__
                          )
  @compiled_example_path Path.expand(
                           "../../../../docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json",
                           __DIR__
                         )

  @external_resource @mermaid_path
  @external_resource @sidecar_path
  @external_resource @validation_report_path
  @external_resource @compiled_example_path

  @mermaid_source File.read!(@mermaid_path)
  @sidecar_json @sidecar_path |> File.read!() |> Jason.decode!()
  @validation_report_json @validation_report_path |> File.read!() |> Jason.decode!()
  @compiled_example_json @compiled_example_path |> File.read!() |> Jason.decode!()
  @fixture_jsons %{
    "planned_tool_answer.sidecar.json" => @sidecar_json,
    "planned_tool_answer.validation-report.example.json" => @validation_report_json,
    "planned_tool_answer.compiled.example.json" => @compiled_example_json
  }

  def workflow_key, do: @workflow_key

  def workflow_attrs do
    %{
      key: @workflow_key,
      name: "Planned Tool Answer",
      description: "App-managed storefront assistant workflow template.",
      status: "active",
      metadata: %{
        "source" => "phase_67_template_bootstrap",
        "template_key" => @workflow_key
      }
    }
  end

  def source_bundle do
    mermaid_source = fixture_text!("planned_tool_answer.mmd")
    sidecar_json = fixture_json!("planned_tool_answer.sidecar.json")
    validation_report_json = fixture_json!("planned_tool_answer.validation-report.example.json")
    compiled_workflow_json = runtime_compiled_workflow(mermaid_source, sidecar_json)
    manifest = compiled_workflow_json["source_manifest"]

    %{
      workflow_key: @workflow_key,
      mermaid_source: mermaid_source,
      sidecar_json: sidecar_json,
      compiled_workflow_json: compiled_workflow_json,
      validation_report_json: validation_report_json,
      source_manifest: manifest,
      graph_hash: manifest["graph_hash"],
      sidecar_hash: manifest["sidecar_hash"],
      compiled_hash: manifest["compiled_hash"],
      hash_status: manifest["hash_status"],
      compiler_name: @compiler["name"],
      compiler_version: @compiler["version"],
      compiler_contract_version: @compiler["contract_version"],
      metadata: %{
        "source" => "phase_67_template_bootstrap",
        "template_key" => @workflow_key,
        "graph_hash" => manifest["graph_hash"],
        "compiled_hash" => manifest["compiled_hash"]
      }
    }
  end

  def version_attrs do
    bundle = source_bundle()

    %{
      mermaid_source: bundle.mermaid_source,
      sidecar_json: bundle.sidecar_json,
      compiled_workflow_json: bundle.compiled_workflow_json,
      validation_report_json: bundle.validation_report_json,
      source_manifest: bundle.source_manifest,
      graph_hash: bundle.graph_hash,
      sidecar_hash: bundle.sidecar_hash,
      compiled_hash: bundle.compiled_hash,
      hash_status: bundle.hash_status,
      compiler_name: bundle.compiler_name,
      compiler_version: bundle.compiler_version,
      compiler_contract_version: bundle.compiler_contract_version,
      metadata: bundle.metadata
    }
  end

  def safe? do
    bundle = source_bundle()

    ArtifactSafety.safe?(bundle.sidecar_json) and
      ArtifactSafety.safe?(bundle.compiled_workflow_json)
  end

  defp runtime_compiled_workflow(mermaid_source, sidecar_json) do
    graph_hash = hash(mermaid_source)
    sidecar_hash = hash(sidecar_json)

    compiled =
      "planned_tool_answer.compiled.example.json"
      |> fixture_json!()
      |> Map.drop(["example", "not_runtime_artifact"])
      |> Map.put("kind", "compiled_agentic_workflow")
      |> Map.put("compiler", @compiler)
      |> put_in(["workflow_version", "workflow_key"], @workflow_key)
      |> put_in(["source_manifest", "graph_hash"], graph_hash)
      |> put_in(["source_manifest", "sidecar_hash"], sidecar_hash)
      |> put_in(["source_manifest", "hash_status"], "computed")

    compiled_hash =
      compiled
      |> put_in(["source_manifest", "compiled_hash"], String.duplicate("0", 64))
      |> hash()

    put_in(compiled, ["source_manifest", "compiled_hash"], compiled_hash)
  end

  defp fixture_json!(filename) do
    Map.fetch!(@fixture_jsons, filename)
  end

  defp fixture_text!("planned_tool_answer.mmd"), do: @mermaid_source

  defp hash(value) when is_binary(value), do: do_hash(value)

  defp hash(value) do
    value
    |> SchemaDefinition.canonical_json()
    |> do_hash()
  end

  defp do_hash(value) do
    :crypto.hash(:sha256, value)
    |> Base.encode16(case: :lower)
  end
end
