defmodule AgenticAssistantPlatformVe.Chat.MoneyAmount do
  @moduledoc false

  @spec normalize(String.t()) :: String.t() | nil
  def normalize(amount) when is_binary(amount) do
    amount
    |> String.trim()
    |> String.replace(~r/\s/u, "")
    |> normalize_separators()
    |> Decimal.new()
    |> Decimal.normalize()
    |> Decimal.to_string(:normal)
  rescue
    Decimal.Error -> nil
  end

  def normalize(_amount), do: nil

  defp normalize_separators(amount) do
    dots = separator_positions(amount, ".")
    commas = separator_positions(amount, ",")

    cond do
      dots != [] and commas != [] ->
        normalize_mixed_separators(amount, List.last(dots), List.last(commas))

      dots != [] ->
        normalize_single_separator(amount, ".", dots)

      commas != [] ->
        normalize_single_separator(amount, ",", commas)

      true ->
        amount
    end
  end

  defp separator_positions(amount, separator) do
    amount
    |> String.graphemes()
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {^separator, index} -> [index]
      {_character, _index} -> []
    end)
  end

  defp normalize_mixed_separators(amount, last_dot, last_comma) when last_dot > last_comma do
    amount
    |> String.replace(",", "")
    |> keep_decimal_separator(".")
  end

  defp normalize_mixed_separators(amount, _last_dot, _last_comma) do
    amount
    |> String.replace(".", "")
    |> keep_decimal_separator(",")
  end

  defp normalize_single_separator(amount, separator, positions) do
    fractional_digits = String.length(amount) - List.last(positions) - 1

    cond do
      length(positions) == 1 and fractional_digits in 1..2 ->
        keep_decimal_separator(amount, separator)

      length(positions) > 1 and fractional_digits in 1..2 ->
        keep_decimal_separator(amount, separator)

      true ->
        String.replace(amount, separator, "")
    end
  end

  defp keep_decimal_separator(amount, separator) do
    parts = String.split(amount, separator)
    decimal = List.last(parts)
    integer = parts |> Enum.drop(-1) |> Enum.join()
    "#{integer}.#{decimal}"
  end
end
