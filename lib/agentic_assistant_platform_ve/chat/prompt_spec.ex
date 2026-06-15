defmodule AgenticAssistantPlatformVe.Chat.PromptSpec do
  @moduledoc """
  Metadata contract for a prompt layer.

  `PromptSpec` describes ownership, phase, prompt tier, format, and persistence
  policy. It does not contain prompt content.
  """

  @formats ~w(xml json_schema text markdown)a
  @tiers ~w(stable context volatile model_output)a
  @roles ~w(system user assistant tool model mixed)a
  @determinisms ~w(deterministic non_deterministic)a
  @persistence_policies ~w(hash_only safe_metadata never)a
  @phases ~w(
    admin_preview
    agent_memory
    final_answer
    planner
    planner_after_tools
    shared
    terminal_decision
    tool_orchestrator
  )a

  @enforce_keys [
    :id,
    :version,
    :owner,
    :phase,
    :tier,
    :role,
    :format,
    :determinism,
    :priority,
    :persistence_policy
  ]
  defstruct [
    :id,
    :version,
    :owner,
    :phase,
    :tier,
    :role,
    :format,
    :determinism,
    :priority,
    :token_cap,
    :schema_ref,
    :persistence_policy,
    :current_layer,
    :language_metadata,
    :status,
    cache_candidate?: false
  ]

  def formats, do: @formats
  def tiers, do: @tiers
  def roles, do: @roles
  def determinisms, do: @determinisms
  def persistence_policies, do: @persistence_policies
  def phases, do: @phases

  def new(attrs) when is_map(attrs) or is_list(attrs) do
    attrs = Map.new(attrs)

    with {:ok, id} <- required_string(attrs, :id),
         {:ok, version} <- required_string(attrs, :version),
         {:ok, owner} <- required_string(attrs, :owner),
         {:ok, phase} <- required_phase(attrs),
         {:ok, tier} <- enum_attr(attrs, :tier, @tiers),
         {:ok, role} <- enum_attr(attrs, :role, @roles),
         {:ok, format} <- enum_attr(attrs, :format, @formats),
         {:ok, determinism} <- enum_attr(attrs, :determinism, @determinisms),
         {:ok, persistence_policy} <-
           enum_attr(attrs, :persistence_policy, @persistence_policies),
         {:ok, priority} <- priority(attrs),
         {:ok, token_cap} <- optional_positive_integer(attrs, :token_cap),
         {:ok, schema_ref} <- optional_string(attrs, :schema_ref),
         {:ok, current_layer} <- optional_string(attrs, :current_layer),
         {:ok, status} <- optional_string(attrs, :status),
         {:ok, language_metadata} <- language_metadata(attrs, phase, role, format),
         :ok <-
           validate_combinations(%{
             tier: tier,
             role: role,
             format: format,
             determinism: determinism,
             persistence_policy: persistence_policy,
             schema_ref: schema_ref
           }) do
      {:ok,
       %__MODULE__{
         id: id,
         version: version,
         owner: owner,
         phase: phase,
         tier: tier,
         role: role,
         format: format,
         determinism: determinism,
         priority: priority,
         token_cap: token_cap,
         schema_ref: schema_ref,
         persistence_policy: persistence_policy,
         current_layer: current_layer,
         language_metadata: language_metadata,
         status: status,
         cache_candidate?: cache_candidate?(attrs, tier, determinism)
       }}
    end
  end

  def new(_attrs), do: {:error, :invalid_attrs}

  def new!(attrs) do
    case new(attrs) do
      {:ok, spec} -> spec
      {:error, reason} -> raise ArgumentError, "invalid prompt spec: #{inspect(reason)}"
    end
  end

  def to_safe_map(%__MODULE__{} = spec) do
    %{
      "id" => spec.id,
      "version" => spec.version,
      "owner" => spec.owner,
      "phase" => Atom.to_string(spec.phase),
      "tier" => Atom.to_string(spec.tier),
      "role" => Atom.to_string(spec.role),
      "format" => Atom.to_string(spec.format),
      "determinism" => Atom.to_string(spec.determinism),
      "priority" => spec.priority,
      "token_cap" => spec.token_cap,
      "schema_ref" => spec.schema_ref,
      "persistence_policy" => Atom.to_string(spec.persistence_policy),
      "current_layer" => spec.current_layer,
      "language_metadata" => spec.language_metadata,
      "status" => spec.status,
      "cache_candidate" => spec.cache_candidate?
    }
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp validate_combinations(%{
         tier: :model_output,
         role: role,
         determinism: determinism,
         persistence_policy: persistence_policy
       }) do
    cond do
      role != :model ->
        {:error, {:invalid_model_output_role, role}}

      determinism != :non_deterministic ->
        {:error, {:invalid_model_output_determinism, determinism}}

      persistence_policy not in [:safe_metadata, :never] ->
        {:error, {:invalid_model_output_persistence_policy, persistence_policy}}

      true ->
        :ok
    end
  end

  defp validate_combinations(%{role: :model}) do
    {:error, :model_role_requires_model_output_tier}
  end

  defp validate_combinations(%{determinism: :non_deterministic}) do
    {:error, :non_deterministic_requires_model_output_tier}
  end

  defp validate_combinations(%{format: :json_schema, schema_ref: nil}) do
    {:error, :json_schema_requires_schema_ref}
  end

  defp validate_combinations(_attrs), do: :ok

  defp cache_candidate?(attrs, tier, determinism) do
    case fetch_attr(attrs, :cache_candidate?) do
      value when is_boolean(value) -> value
      _other -> tier == :stable and determinism == :deterministic
    end
  end

  defp required_phase(attrs) do
    attrs
    |> fetch_attr(:phase)
    |> normalize_phase()
  end

  defp normalize_phase(value) when value in @phases, do: {:ok, value}

  defp normalize_phase(value) when is_binary(value) do
    value =
      value
      |> String.trim()
      |> String.replace("-", "_")

    case Enum.find(@phases, &(Atom.to_string(&1) == value)) do
      nil -> {:error, {:invalid_phase, value}}
      phase -> {:ok, phase}
    end
  end

  defp normalize_phase(_value), do: {:error, {:missing_required, :phase}}

  defp enum_attr(attrs, key, allowed) do
    value = fetch_attr(attrs, key)

    cond do
      value in allowed ->
        {:ok, value}

      is_binary(value) ->
        normalized =
          value
          |> String.trim()
          |> String.replace("-", "_")

        case Enum.find(allowed, &(Atom.to_string(&1) == normalized)) do
          nil -> {:error, {:invalid_enum, key, value}}
          atom -> {:ok, atom}
        end

      true ->
        {:error, {:invalid_enum, key, value}}
    end
  end

  defp required_string(attrs, key) do
    attrs
    |> fetch_attr(key)
    |> normalize_required_string(key)
  end

  defp normalize_required_string(value, _key)
       when is_atom(value) and not is_nil(value) and value not in [true, false] do
    value
    |> Atom.to_string()
    |> String.trim()
    |> case do
      "" -> {:error, :invalid_required_atom}
      value -> {:ok, value}
    end
  end

  defp normalize_required_string(value, key) when is_binary(value) do
    value =
      value
      |> String.trim()

    if value == "", do: {:error, {:missing_required, key}}, else: {:ok, value}
  end

  defp normalize_required_string(_value, key), do: {:error, {:missing_required, key}}

  defp optional_string(attrs, key) do
    case fetch_attr(attrs, key) do
      nil ->
        {:ok, nil}

      value when is_atom(value) ->
        {:ok, Atom.to_string(value)}

      value when is_binary(value) ->
        value =
          value
          |> String.trim()

        {:ok, if(value == "", do: nil, else: value)}

      value ->
        {:error, {:invalid_optional_string, key, value}}
    end
  end

  defp priority(attrs) do
    case fetch_attr(attrs, :priority) do
      value when is_integer(value) and value >= 0 -> {:ok, value}
      value -> {:error, {:invalid_priority, value}}
    end
  end

  defp optional_positive_integer(attrs, key) do
    case fetch_attr(attrs, key) do
      nil -> {:ok, nil}
      value when is_integer(value) and value > 0 -> {:ok, value}
      value -> {:error, {:invalid_positive_integer, key, value}}
    end
  end

  defp language_metadata(attrs, phase, role, format) do
    default = default_language_metadata(phase, role, format)

    case fetch_attr(attrs, :language_metadata) do
      nil ->
        {:ok, default}

      metadata when is_map(metadata) ->
        metadata
        |> Map.new(fn {key, value} -> {to_string(key), value} end)
        |> normalize_language_metadata(default)

      value ->
        {:error, {:invalid_language_metadata, value}}
    end
  end

  defp normalize_language_metadata(metadata, default) do
    metadata = Map.merge(default, metadata)

    if Enum.all?(metadata, fn {_key, value} -> is_binary(value) and String.trim(value) != "" end) do
      {:ok, Map.new(metadata, fn {key, value} -> {key, String.trim(value)} end)}
    else
      {:error, :invalid_language_metadata}
    end
  end

  defp default_language_metadata(phase, role, format) do
    %{
      "contract_language" => contract_language(role, format),
      "shopper_visible_language" => shopper_visible_language(phase),
      "schema_field_language" => "en",
      "xml_tag_language" => xml_tag_language(format)
    }
  end

  defp contract_language(_role, :json_schema), do: "en"
  defp contract_language(:user, :text), do: "user_supplied_redacted"
  defp contract_language(_role, _format), do: "es"

  defp shopper_visible_language(:agent_memory), do: "not_applicable"
  defp shopper_visible_language(_phase), do: "es"

  defp xml_tag_language(:xml), do: "es"
  defp xml_tag_language(_format), do: "not_applicable"

  defp fetch_attr(attrs, key), do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key)))
end
