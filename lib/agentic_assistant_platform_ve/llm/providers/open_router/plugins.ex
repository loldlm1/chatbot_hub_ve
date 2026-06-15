defmodule AgenticAssistantPlatformVe.LLM.Providers.OpenRouter.Plugins do
  @moduledoc false

  @response_healing_plugin_id "response-healing"

  def response_healing_plugin_id, do: @response_healing_plugin_id

  def request_plugins(response_format, opts) do
    opts
    |> Keyword.get(:plugins, [])
    |> normalize_plugins()
    |> apply_response_healing(response_format, opts)
  end

  def plugin_ids(response_format, opts) do
    response_format
    |> request_plugins(opts)
    |> Enum.map(&plugin_id/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  def response_healing_requested?(response_format, opts) do
    response_healing_applicable?(response_format, opts) and response_healing_enabled?(opts)
  end

  defp apply_response_healing(plugins, response_format, opts) do
    cond do
      not response_healing_applicable?(response_format, opts) ->
        remove_response_healing_plugin(plugins)

      response_healing_enabled?(opts) ->
        put_response_healing_plugin(plugins, %{"id" => @response_healing_plugin_id})

      true ->
        put_response_healing_plugin(plugins, %{
          "id" => @response_healing_plugin_id,
          "enabled" => false
        })
    end
  end

  defp response_healing_applicable?(response_format, opts) do
    Keyword.get(opts, :stream, false) != true and json_response_format?(response_format)
  end

  defp json_response_format?(%{"type" => type})
       when type in ["json_schema", "json_object"],
       do: true

  defp json_response_format?(_response_format), do: false

  defp response_healing_enabled?(opts) do
    Keyword.get(opts, :openrouter_response_healing, Keyword.get(opts, :response_healing, true)) !=
      false
  end

  defp put_response_healing_plugin(plugins, plugin) do
    if Enum.any?(plugins, &(plugin_id(&1) == @response_healing_plugin_id)) do
      Enum.map(plugins, fn existing ->
        if plugin_id(existing) == @response_healing_plugin_id do
          existing |> Map.drop(["enabled"]) |> Map.merge(plugin)
        else
          existing
        end
      end)
    else
      plugins ++ [plugin]
    end
  end

  defp remove_response_healing_plugin(plugins) do
    Enum.reject(plugins, &(plugin_id(&1) == @response_healing_plugin_id))
  end

  defp normalize_plugins(plugins) when is_list(plugins) do
    plugins
    |> Enum.flat_map(&normalize_plugin/1)
    |> Enum.uniq_by(&plugin_id/1)
  end

  defp normalize_plugins(_plugins), do: []

  defp normalize_plugin(%{} = plugin) do
    plugin =
      Map.new(plugin, fn {key, value} -> {to_string(key), value} end)

    case plugin_id(plugin) do
      id when is_binary(id) and id != "" -> [Map.put(plugin, "id", id)]
      _id -> []
    end
  end

  defp normalize_plugin(id) when is_binary(id) do
    id = String.trim(id)
    if id == "", do: [], else: [%{"id" => id}]
  end

  defp normalize_plugin(_plugin), do: []

  defp plugin_id(%{"id" => id}) when is_binary(id), do: String.trim(id)
  defp plugin_id(_plugin), do: nil
end
