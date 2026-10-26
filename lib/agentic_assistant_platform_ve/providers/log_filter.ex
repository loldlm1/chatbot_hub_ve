defmodule AgenticAssistantPlatformVe.Providers.LogFilter do
  @moduledoc """
  Removes provider and private assistant-process payloads before any Logger handler sees them.

  Provider errors may contain credentials, prompts and raw response bodies. The
  application reports bounded classifications separately at its own boundary.
  """

  def install do
    case :logger.add_primary_filter(__MODULE__, {&__MODULE__.filter/2, nil}) do
      :ok -> :ok
      {:error, {:already_exist, __MODULE__}} -> :ok
    end
  end

  def filter(%{meta: meta} = event, _config) do
    if library_event?(event) do
      %{
        event
        | msg: {:string, "Provider library diagnostic; payload omitted"},
          meta: Map.take(meta, [:time, :pid, :gl, :mfa])
      }
    else
      :ignore
    end
  end

  def filter(_event, _config), do: :ignore

  defp library_event?(%{meta: %{mfa: {module, _, _}}} = event) do
    library?(module) or library_report?(event)
  end

  defp library_event?(event), do: library_report?(event)

  # OTP termination reports use OTP's mfa, while callback state and stack frames
  # identify the provider process. Those reports can contain its entire request.
  defp library_report?(%{msg: {:report, report}}), do: contains_library?(report)
  defp library_report?(_event), do: false

  defp contains_library?(value) when is_atom(value), do: library?(value)

  defp contains_library?(value) when is_map(value),
    do: Enum.any?(Map.to_list(value), &contains_library?/1)

  defp contains_library?(value) when is_tuple(value),
    do: value |> Tuple.to_list() |> contains_library?()

  defp contains_library?([head | tail]),
    do: contains_library?(head) or contains_library?(tail)

  defp contains_library?(_value), do: false

  defp library?(module) when is_atom(module) do
    name = Atom.to_string(module)

    name in [
      "Elixir.ReqLLM",
      "Elixir.BeamWeaver",
      "Elixir.Req",
      "Elixir.Finch",
      "Elixir.Mint",
      "Elixir.Bandit",
      "Elixir.ThousandIsland",
      "Elixir.AgenticAssistantPlatformVe.Assistant"
    ] or
      String.starts_with?(name, [
        "Elixir.ReqLLM.",
        "Elixir.BeamWeaver.",
        "Elixir.Req.",
        "Elixir.Finch.",
        "Elixir.Mint.",
        "Elixir.Bandit.",
        "Elixir.ThousandIsland.",
        "Elixir.AgenticAssistantPlatformVe.Assistant."
      ])
  end
end
