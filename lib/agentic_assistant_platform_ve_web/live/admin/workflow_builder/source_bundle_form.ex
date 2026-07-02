defmodule AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.SourceBundleForm do
  import Phoenix.Component, only: [to_form: 2]

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Workflow

  @max_mermaid_bytes 200_000
  @max_json_bytes 1_000_000

  def initial_attrs(%Workflow{} = workflow) do
    %{
      "workflow_key" => workflow.key || "",
      "workflow_name" => workflow.name || "",
      "version_label" => "",
      "mermaid_source" => "",
      "sidecar_json_text" => "",
      "compiled_workflow_json_text" => "",
      "persist_invalid" => "false"
    }
  end

  def initial_attrs(_workflow) do
    %{
      "workflow_key" => "",
      "workflow_name" => "",
      "version_label" => "",
      "mermaid_source" => "",
      "sidecar_json_text" => "",
      "compiled_workflow_json_text" => "",
      "persist_invalid" => "false"
    }
  end

  def form(attrs), do: to_form(attrs || initial_attrs(nil), as: :source_bundle)

  def decode(params, upload_texts \\ %{}) do
    attrs =
      initial_attrs(nil)
      |> Map.merge(params || %{})
      |> merge_upload_text(upload_texts, "mermaid_source")
      |> merge_upload_text(upload_texts, "sidecar_json_text")
      |> merge_upload_text(upload_texts, "compiled_workflow_json_text")

    with :ok <- validate_text_size(attrs["mermaid_source"], @max_mermaid_bytes, "Mermaid source"),
         :ok <- validate_text_size(attrs["sidecar_json_text"], @max_json_bytes, "Sidecar JSON"),
         :ok <-
           validate_text_size(
             attrs["compiled_workflow_json_text"],
             @max_json_bytes,
             "Compiled workflow JSON"
           ),
         {:ok, sidecar_json} <- decode_json(attrs["sidecar_json_text"], "Sidecar JSON"),
         {:ok, compiled_json} <-
           decode_json(attrs["compiled_workflow_json_text"], "Compiled workflow JSON") do
      {:ok, workflow_attrs(attrs), version_attrs(attrs, sidecar_json, compiled_json), attrs}
    else
      {:error, message} -> {:error, message, attrs}
    end
  end

  def clear_source_text(attrs) do
    attrs
    |> Map.put("mermaid_source", "")
    |> Map.put("sidecar_json_text", "")
    |> Map.put("compiled_workflow_json_text", "")
  end

  def issue_counts(%{report: report}), do: issue_counts(report)

  def issue_counts(%{"summary" => summary}) do
    %{
      errors: summary["error_count"] || 0,
      warnings: summary["warning_count"] || 0,
      infos: summary["info_count"] || 0
    }
  end

  def issue_counts(_report), do: %{errors: 0, warnings: 0, infos: 0}

  def unsafe_preview?(%{report: report}) do
    report
    |> issue_list()
    |> Enum.any?(fn issue ->
      issue["phase"] == "security" or String.contains?(to_string(issue["code"]), "unsafe")
    end)
  end

  def unsafe_preview?(_preview), do: false

  defp merge_upload_text(attrs, upload_texts, key) do
    case Map.get(upload_texts, key) do
      value when is_binary(value) and value != "" -> Map.put(attrs, key, value)
      _value -> attrs
    end
  end

  defp workflow_attrs(attrs) do
    %{
      key: normalize(attrs["workflow_key"]),
      name: normalize(attrs["workflow_name"]),
      description: "Admin-authored workflow source bundle.",
      status: "active",
      metadata: %{"source" => "admin_workflow_builder"}
    }
  end

  defp version_attrs(attrs, sidecar_json, compiled_json) do
    %{
      version_label: normalize(attrs["version_label"]),
      mermaid_source: attrs["mermaid_source"] || "",
      sidecar_json: sidecar_json,
      compiled_workflow_json: compiled_json,
      persist_invalid: truthy?(attrs["persist_invalid"])
    }
  end

  defp validate_text_size(value, max_bytes, label) when is_binary(value) do
    if byte_size(value) <= max_bytes do
      :ok
    else
      {:error, "#{label} is too large."}
    end
  end

  defp validate_text_size(_value, _max_bytes, _label), do: :ok

  defp decode_json(value, label) when is_binary(value) do
    value = String.trim(value)

    if value == "" do
      {:ok, %{}}
    else
      case Jason.decode(value) do
        {:ok, %{} = decoded} -> {:ok, decoded}
        {:ok, _decoded} -> {:error, "#{label} must be a JSON object."}
        {:error, _reason} -> {:error, "#{label} is not valid JSON."}
      end
    end
  end

  defp decode_json(_value, _label), do: {:ok, %{}}

  defp issue_list(%{"errors" => errors, "warnings" => warnings, "infos" => infos}) do
    List.wrap(errors) ++ List.wrap(warnings) ++ List.wrap(infos)
  end

  defp issue_list(_report), do: []

  defp normalize(value) when is_binary(value), do: String.trim(value)
  defp normalize(value), do: value

  defp truthy?(value) when value in [true, "true", "on", "1", 1], do: true
  defp truthy?(_value), do: false
end
