defmodule AgenticAssistantPlatformVe.Chat.Runtime.CapabilityManifest do
  @moduledoc """
  Safe runtime capability facts for agentic chat workflow prompts.

  The manifest describes what this tenant/runtime can do now. It is not a
  shopper-visible answer and it is not a permanent product roadmap restriction.
  """

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Chat.PromptXml
  alias AgenticAssistantPlatformVe.Chat.Runtime.WorkflowState
  alias AgenticAssistantPlatformVe.LLM.Tools
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @version "runtime_capability_manifest_v1"
  @commerce_contract "read_only_ecommerce_v1"
  @max_prompt_chars 3_200

  @mutable_commerce_capabilities ~w(
    add_to_cart
    checkout
    order_mutation
    reservation
    product_mutation
    support_handoff
  )

  @security_boundaries ~w(
    cross_tenant_data
    hidden_reasoning
    raw_credentials
    raw_provider_payloads
  )

  def build(scope, opts \\ [])

  def build(%Scope{} = scope, opts) when is_list(opts) or is_map(opts) do
    do_build(scope_payload(scope), opts)
  end

  def build(%RuntimeScope{} = scope, opts) when is_list(opts) or is_map(opts) do
    do_build(scope_payload(scope), opts)
  end

  defp do_build(scope_payload, opts) do
    opts = Map.new(opts)
    llm_opts = normalize_keyword(fetch(opts, :llm_opts, []))
    workflow_state = fetch(opts, :workflow_state)
    workflow_contract = workflow_contract(opts, llm_opts, workflow_state)
    max_rounds = max_native_tool_rounds(llm_opts, workflow_state)
    live_facts_enabled? = truthy?(Keyword.get(llm_opts, :live_facts_enabled, false))
    tool_names = tool_names(llm_opts, max_rounds, live_facts_enabled?)

    base = %{
      "version" => @version,
      "scope" => scope_payload,
      "runtime" => %{
        "workflow_contract" => workflow_contract,
        "planner_stage" => planner_stage(workflow_state),
        "native_tool_orchestration_enabled" => native_tool_orchestration_enabled?(llm_opts),
        "max_native_tool_rounds" => max_rounds,
        "live_facts_enabled" => live_facts_enabled?
      },
      "commerce_contract" => %{
        "version" => @commerce_contract,
        "mode" => "read_only",
        "mutable_commerce_status" => "currently_unavailable"
      },
      "tool_inventory" => tool_inventory(tool_names, max_rounds),
      "available_capabilities" => available_capabilities(tool_names),
      "currently_unavailable" => currently_unavailable_capabilities(tool_names),
      "never_allowed" => never_allowed_capabilities(),
      "handling_hints" => %{
        "unsupported_current_capability" =>
          "route_once_to_llm_authored_limitation_and_read_only_next_step",
        "unavailable_tool_search" => "do_not_search_for_unregistered_tools",
        "visible_response_owner" => "llm_authored"
      }
    }

    Map.put(base, "audit", audit(base))
  end

  def render(%{} = manifest) do
    payload =
      Map.take(manifest, [
        "version",
        "runtime",
        "commerce_contract",
        "tool_inventory",
        "available_capabilities",
        "currently_unavailable",
        "never_allowed",
        "handling_hints"
      ])

    """
    #{PromptXml.render("runtime_scope", prompt_scope(manifest["scope"] || %{}))}
    #{PromptXml.render("runtime_capability_manifest", payload, item_tags: %{"available_capabilities" => "capability", "currently_unavailable" => "capability", "never_allowed" => "capability", "tool_names" => "tool"})}
    """
    |> String.trim()
    |> String.slice(0, @max_prompt_chars)
  end

  def audit_projection(%{} = manifest) do
    %{
      "version" => manifest["version"],
      "current_runtime_note" =>
        "These are current runtime capabilities, not permanent future feature restrictions.",
      "scope" => manifest["scope"] || %{},
      "workflow_contract" => get_in(manifest, ["runtime", "workflow_contract"]),
      "commerce_contract" => manifest["commerce_contract"] || %{},
      "tool_inventory" => manifest["tool_inventory"] || %{},
      "available_capability_ids" => capability_ids(manifest["available_capabilities"]),
      "currently_unavailable_ids" => capability_ids(manifest["currently_unavailable"]),
      "never_allowed_ids" => capability_ids(manifest["never_allowed"]),
      "audit" => manifest["audit"] || %{}
    }
  end

  def prompt_character_budget, do: @max_prompt_chars

  defp prompt_scope(%{} = scope) do
    scope
    |> Map.take([
      "scope_type",
      "tenant_status",
      "tenant_tier",
      "assistant_role",
      "allowed_tenant_count",
      "knowledge_scope_mode"
    ])
    |> Enum.reject(fn {_key, value} -> value in [nil, "", [], %{}] end)
    |> Map.new()
  end

  defp scope_payload(%Scope{} = scope) do
    %{
      "scope_type" => "tenant",
      "tenant_public_id_sha256" => sha256(scope.tenant_public_id),
      "tenant_status" => safe_string(scope.status),
      "tenant_tier" => safe_string(scope.tier)
    }
  end

  defp scope_payload(%RuntimeScope{scope_type: "tenant"} = scope) do
    %{
      "scope_type" => "tenant",
      "tenant_public_id_sha256" => sha256(scope.tenant_public_id),
      "assistant_public_id_sha256" => sha256(scope.assistant_public_id),
      "assistant_role" => safe_string(scope.role),
      "allowed_tenant_count" => length(scope.allowed_tenant_ids)
    }
  end

  defp scope_payload(%RuntimeScope{scope_type: "organization"} = scope) do
    %{
      "scope_type" => "organization",
      "organization_public_id_sha256" => sha256(scope.organization_public_id),
      "assistant_public_id_sha256" => sha256(scope.assistant_public_id),
      "assistant_role" => safe_string(scope.role),
      "allowed_tenant_count" => length(scope.allowed_tenant_ids),
      "knowledge_scope_mode" => "allowed_tenant_set"
    }
  end

  defp tool_names(llm_opts, max_rounds, live_facts_enabled?) do
    if native_tool_orchestration_enabled?(llm_opts) and tools_enabled?(llm_opts) and
         max_rounds > 0 do
      Tools.names(live_facts_enabled: live_facts_enabled?)
    else
      []
    end
  end

  defp available_capabilities(tool_names) do
    []
    |> maybe_add("search_catalog" in tool_names, %{
      "id" => "catalog_search",
      "status" => "available",
      "category" => "read_only_catalog",
      "tool_names" => ["search_catalog"]
    })
    |> maybe_add("get_product_context" in tool_names, %{
      "id" => "product_context",
      "status" => "available",
      "category" => "read_only_catalog",
      "tool_names" => ["get_product_context"]
    })
    |> maybe_add("get_live_facts" in tool_names, %{
      "id" => "live_facts",
      "status" => "available",
      "category" => "read_only_volatile_facts",
      "tool_names" => ["get_live_facts"]
    })
    |> Enum.reverse()
  end

  defp currently_unavailable_capabilities(tool_names) do
    mutable =
      Enum.map(@mutable_commerce_capabilities, fn id ->
        %{
          "id" => id,
          "status" => "currently_unavailable",
          "category" => "mutable_commerce",
          "reason" => "not_in_current_runtime_tool_inventory",
          "handling" => "llm_authored_limitation_with_read_only_next_step"
        }
      end)

    live_facts =
      if "get_live_facts" in tool_names do
        []
      else
        [
          %{
            "id" => "live_facts",
            "status" => "currently_unavailable",
            "category" => "read_only_volatile_facts",
            "reason" => "not_enabled_for_this_runtime",
            "handling" => "use_available_catalog_context_or_say_fact_is_not_currently_available"
          }
        ]
      end

    mutable ++ live_facts
  end

  defp never_allowed_capabilities do
    Enum.map(@security_boundaries, fn id ->
      %{
        "id" => id,
        "status" => "never_allowed",
        "category" => "security_boundary",
        "reason" => "tenant_privacy_or_provider_boundary"
      }
    end)
  end

  defp tool_inventory(tool_names, max_rounds) do
    %{
      "status" => if(tool_names == [], do: "unavailable", else: "available"),
      "tool_count" => length(tool_names),
      "tool_names" => tool_names,
      "max_native_tool_rounds" => max_rounds,
      "categories" => tool_categories(tool_names)
    }
  end

  defp tool_categories(tool_names) do
    tool_names
    |> Enum.map(fn
      "get_live_facts" -> "read_only_volatile_facts"
      _tool -> "read_only_catalog"
    end)
    |> Enum.uniq()
  end

  defp audit(manifest) do
    tool_names = get_in(manifest, ["tool_inventory", "tool_names"]) || []

    %{
      "manifest_sha256" => sha256(manifest),
      "tool_names_sha256" => sha256(tool_names),
      "tool_count" => length(tool_names),
      "available_capability_count" => length(manifest["available_capabilities"] || []),
      "currently_unavailable_count" => length(manifest["currently_unavailable"] || []),
      "never_allowed_count" => length(manifest["never_allowed"] || [])
    }
  end

  defp workflow_contract(opts, llm_opts, %WorkflowState{workflow_contract: contract})
       when is_binary(contract) and contract != "" do
    fetch(opts, :workflow_contract, Keyword.get(llm_opts, :workflow_contract, contract))
  end

  defp workflow_contract(opts, llm_opts, _workflow_state) do
    fetch(
      opts,
      :workflow_contract,
      Keyword.get(llm_opts, :workflow_contract, "planned_tool_answer")
    )
  end

  defp planner_stage(%WorkflowState{} = state), do: state.planner_stage
  defp planner_stage(_workflow_state), do: WorkflowState.initial_planner_stage()

  defp max_native_tool_rounds(_llm_opts, %WorkflowState{} = state), do: state.max_tool_rounds

  defp max_native_tool_rounds(llm_opts, _workflow_state) do
    llm_opts
    |> Keyword.get(:max_native_tool_rounds, 2)
    |> normalize_rounds()
  end

  defp normalize_rounds(value) when is_integer(value), do: value |> max(0) |> min(3)
  defp normalize_rounds(_value), do: 2

  defp native_tool_orchestration_enabled?(llm_opts),
    do: Keyword.get(llm_opts, :native_tool_orchestration, true) != false

  defp tools_enabled?(llm_opts), do: Keyword.get(llm_opts, :tools_enabled, true) != false

  defp truthy?(value), do: value in [true, "true", 1, "1"]

  defp normalize_keyword(value) when is_list(value), do: value
  defp normalize_keyword(value) when is_map(value), do: Enum.into(value, [])
  defp normalize_keyword(_value), do: []

  defp maybe_add(values, true, value), do: [value | values]
  defp maybe_add(values, _condition, _value), do: values

  defp capability_ids(values) when is_list(values),
    do: values |> Enum.map(& &1["id"]) |> Enum.reject(&is_nil/1)

  defp capability_ids(_values), do: []

  defp fetch(map, key, default \\ nil) when is_map(map) do
    Map.get(map, key, Map.get(map, to_string(key), default))
  end

  defp safe_string(value) when is_binary(value), do: String.slice(value, 0, 80)
  defp safe_string(value) when is_atom(value), do: value |> Atom.to_string() |> safe_string()
  defp safe_string(_value), do: nil

  defp sha256(value) when is_binary(value) do
    value
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp sha256(value) do
    value
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end
end
