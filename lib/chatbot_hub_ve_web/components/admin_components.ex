defmodule ChatbotHubVeWeb.AdminComponents do
  use ChatbotHubVeWeb, :html

  attr :title, :string, required: true
  attr :subtitle, :string, default: nil
  attr :back, :string, default: nil
  slot :actions

  def admin_header(assigns) do
    ~H"""
    <div class="flex flex-col gap-3 border-b border-base-300 pb-4 sm:flex-row sm:items-end sm:justify-between">
      <div>
        <.link
          :if={@back}
          navigate={@back}
          class="text-sm text-base-content/60 hover:text-base-content"
        >
          Back
        </.link>
        <h1 class="text-2xl font-semibold">{@title}</h1>
        <p :if={@subtitle} class="text-sm text-base-content/60">{@subtitle}</p>
      </div>
      <div :if={@actions != []} class="flex flex-wrap items-center gap-2">
        {render_slot(@actions)}
      </div>
    </div>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true
  attr :href, :string, default: nil

  def stat(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100 p-4">
      <p class="text-xs font-semibold uppercase text-base-content/60">{@label}</p>
      <p class="mt-2 text-2xl font-semibold">{@value}</p>
      <.link :if={@href} navigate={@href} class="mt-2 inline-block text-sm text-primary">Open</.link>
    </div>
    """
  end

  attr :value, :any, required: true

  def badge(assigns) do
    ~H"""
    <span class={["badge badge-sm", badge_class(@value)]}>{to_string(@value || "unknown")}</span>
    """
  end

  attr :rows, :list, required: true

  def count_table(assigns) do
    ~H"""
    <table class="table table-sm">
      <tbody>
        <tr :for={{label, count} <- Enum.sort(@rows)}>
          <td>{label}</td>
          <td class="text-right font-semibold">{count}</td>
        </tr>
        <tr :if={@rows == [] || @rows == %{}}>
          <td class="text-base-content/60">No data</td>
          <td></td>
        </tr>
      </tbody>
    </table>
    """
  end

  def format_datetime(nil), do: "-"

  def format_datetime(%DateTime{} = datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M:%S UTC")
  end

  def format_datetime(%NaiveDateTime{} = datetime) do
    datetime
    |> DateTime.from_naive!("Etc/UTC")
    |> format_datetime()
  end

  def format_money_micros(nil), do: "$0.0000"

  def format_money_micros(micros),
    do: "$#{:erlang.float_to_binary(micros / 1_000_000, decimals: 4)}"

  def safe_json(value) do
    value
    |> scrub_sensitive()
    |> Jason.encode!(pretty: true)
  end

  def parse_json_map(""), do: {:ok, %{}}

  def parse_json_map(value) when is_binary(value) do
    with {:ok, decoded} when is_map(decoded) <- Jason.decode(value) do
      {:ok, decoded}
    else
      {:ok, _other} -> {:error, :not_a_map}
      {:error, _reason} -> {:error, :invalid_json}
    end
  end

  def parse_json_map(_value), do: {:ok, %{}}

  def parse_scopes(value) when is_binary(value) do
    value
    |> String.split([",", "\n"], trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  def total_count(counts) when is_map(counts) do
    counts
    |> Map.values()
    |> Enum.sum()
  end

  def total_count(_counts), do: 0

  defp badge_class(value) do
    case to_string(value || "") do
      value when value in ["active", "succeeded", "ready", "available"] ->
        "badge-success"

      value when value in ["disabled", "deleted", "revoked", "failed", "discarded"] ->
        "badge-error"

      value when value in ["pending", "running", "retryable", "started", "retrying"] ->
        "badge-warning"

      _value ->
        "badge-neutral"
    end
  end

  defp scrub_sensitive(value) when is_map(value) do
    Map.new(value, fn {key, nested} ->
      if sensitive_key?(key) do
        {key, "[REDACTED]"}
      else
        {key, scrub_sensitive(nested)}
      end
    end)
  end

  defp scrub_sensitive(value) when is_list(value), do: Enum.map(value, &scrub_sensitive/1)
  defp scrub_sensitive(value), do: value

  defp sensitive_key?(key) do
    key
    |> to_string()
    |> String.downcase()
    |> then(&Regex.match?(~r/(token|secret|password|api[_-]?key|credential|prompt|message)/, &1))
  end
end
