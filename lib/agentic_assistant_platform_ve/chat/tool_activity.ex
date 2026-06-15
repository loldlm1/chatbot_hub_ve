defmodule AgenticAssistantPlatformVe.Chat.ToolActivity do
  @moduledoc false

  alias AgenticAssistantPlatformVe.Chat.Redactor

  @max_chars 140
  @fallback_text "Estoy revisando informacion disponible para responder mejor."
  @progress_key "workflow_progress"
  @progress_labels %{
    "understanding" => "Entendiendo tu consulta",
    "planning" => "Organizando la mejor respuesta",
    "capability_review" => "Revisando capacidades disponibles",
    "checking_catalog" => "Consultando el catalogo",
    "validating_options" => "Validando opciones",
    "validating_evidence" => "Validando evidencia disponible",
    "preparing_answer" => "Preparando respuesta",
    "long_wait" => "Esto esta tardando mas de lo normal",
    "degraded_wait" => "Seguimos trabajando; puedes detener si lo prefieres",
    "recovery_check" => "Revisando una ruta segura"
  }
  @progress_states %{
    "long_wait" => "waiting",
    "degraded_wait" => "degraded"
  }
  @default_progress_phase "understanding"

  def fallback_text, do: @fallback_text
  def workflow_progress_key, do: @progress_key
  def progress_phases, do: Map.keys(@progress_labels)

  def public_text(value, opts \\ []) do
    value
    |> sanitize_text()
    |> case do
      "" ->
        if Keyword.get(opts, :fallback, true), do: @fallback_text, else: ""

      text ->
        text
    end
  end

  def metadata(value, opts \\ []) do
    case public_text(value, opts) do
      "" -> %{}
      text -> %{"tool_activity_text" => text}
    end
  end

  def put_metadata(metadata, value, opts \\ [])

  def put_metadata(metadata, value, opts) when is_map(metadata) do
    Map.merge(metadata, metadata(value, opts))
  end

  def put_metadata(_metadata, value, opts), do: metadata(value, opts)

  def clear_metadata(metadata) when is_map(metadata),
    do: Map.drop(metadata, ["tool_activity_text", @progress_key])

  def clear_metadata(_metadata), do: %{}

  def progress_metadata(phase_id, _metadata \\ %{}) do
    phase_id = normalize_progress_phase(phase_id)

    %{
      @progress_key => %{
        "phase_id" => phase_id,
        "label" => Map.fetch!(@progress_labels, phase_id),
        "state" => Map.get(@progress_states, phase_id, "active")
      }
    }
  end

  def put_progress_metadata(metadata, phase_id, opts \\ [])

  def put_progress_metadata(metadata, phase_id, opts) when is_map(metadata) do
    Map.merge(metadata, progress_metadata(phase_id, opts))
  end

  def put_progress_metadata(_metadata, phase_id, opts), do: progress_metadata(phase_id, opts)

  def public_progress(metadata) when is_map(metadata) do
    phase_id =
      metadata
      |> progress_value()
      |> progress_phase_from_value()

    if phase_id do
      Map.fetch!(progress_metadata(phase_id), @progress_key)
    end
  end

  def public_progress(_metadata), do: nil

  def progress_phase(metadata, default \\ nil)

  def progress_phase(metadata, default) when is_map(metadata) do
    phase_id =
      metadata
      |> progress_value()
      |> progress_phase_from_value()

    phase_id || normalize_progress_phase(default)
  end

  def progress_phase(_metadata, default), do: normalize_progress_phase(default)

  defp sanitize_text(value) when is_binary(value) do
    value
    |> String.trim()
    |> Redactor.redact()
    |> elem(0)
    |> String.replace(~r/\s+/, " ")
    |> String.slice(0, @max_chars)
    |> String.trim()
  end

  defp sanitize_text(_value), do: ""

  defp progress_value(%{} = metadata) do
    metadata[@progress_key] ||
      metadata[:workflow_progress] ||
      metadata["progress"] ||
      metadata[:progress] ||
      metadata
  end

  defp progress_phase_from_value(%{} = value) do
    value["phase_id"]
    |> Kernel.||(value[:phase_id])
    |> Kernel.||(value["phase"])
    |> Kernel.||(value[:phase])
    |> normalize_progress_phase(nil)
  end

  defp progress_phase_from_value(value), do: normalize_progress_phase(value, nil)

  defp normalize_progress_phase(value, fallback \\ @default_progress_phase)

  defp normalize_progress_phase(value, fallback) when is_atom(value) do
    value
    |> Atom.to_string()
    |> normalize_progress_phase(fallback)
  end

  defp normalize_progress_phase(value, fallback) when is_binary(value) do
    phase_id =
      value
      |> String.trim()
      |> String.downcase()

    if Map.has_key?(@progress_labels, phase_id), do: phase_id, else: fallback
  end

  defp normalize_progress_phase(_value, fallback), do: fallback
end
