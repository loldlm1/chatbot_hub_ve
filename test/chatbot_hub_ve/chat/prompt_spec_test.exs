defmodule ChatbotHubVe.Chat.PromptSpecTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.PromptSpec

  test "normalizes supported prompt spec fields" do
    assert {:ok, spec} =
             PromptSpec.new(%{
               "id" => "planner_contract_initial",
               "version" => "phase_50_prompt_layers_v1",
               "owner" => "Chat.PromptBuilder",
               "phase" => "planner",
               "tier" => "stable",
               "role" => "system",
               "format" => "xml",
               "determinism" => "deterministic",
               "priority" => 10,
               "token_cap" => 1_200,
               "persistence_policy" => "hash_only",
               "current_layer" => "planner_contract"
             })

    assert spec.id == "planner_contract_initial"
    assert spec.phase == :planner
    assert spec.tier == :stable
    assert spec.role == :system
    assert spec.format == :xml
    assert spec.determinism == :deterministic
    assert spec.persistence_policy == :hash_only
    assert spec.cache_candidate? == true
    assert spec.token_cap == 1_200
    assert spec.current_layer == "planner_contract"
  end

  test "supports all planned formats and persistence policies" do
    assert PromptSpec.formats() == [:xml, :json_schema, :text, :markdown]
    assert PromptSpec.persistence_policies() == [:hash_only, :safe_metadata, :never]
  end

  test "builds safe maps without prompt content fields" do
    spec =
      PromptSpec.new!(%{
        id: "latest_user_message",
        version: "phase_50_prompt_layers_v1",
        owner: "Chat.PromptBuilder",
        phase: :planner,
        tier: :volatile,
        role: :user,
        format: :text,
        determinism: :deterministic,
        priority: 100,
        persistence_policy: :hash_only,
        current_layer: "latest_user_message"
      })

    safe_map = PromptSpec.to_safe_map(spec)

    assert safe_map["id"] == "latest_user_message"
    assert safe_map["format"] == "text"
    refute Map.has_key?(safe_map, "content")
    refute Map.has_key?(safe_map, "prompt")
    refute Map.has_key?(safe_map, "raw_messages")
  end

  test "rejects unsupported formats and persistence policies" do
    attrs = valid_attrs()

    assert {:error, {:invalid_enum, :format, "yaml"}} =
             PromptSpec.new(%{attrs | format: "yaml"})

    assert {:error, {:invalid_enum, :persistence_policy, "raw_content"}} =
             PromptSpec.new(%{attrs | persistence_policy: "raw_content"})
  end

  test "rejects unsafe model-output combinations" do
    attrs =
      valid_attrs()
      |> Map.merge(%{
        id: "planner_json_output",
        tier: :model_output,
        role: :model,
        format: :json_schema,
        determinism: :non_deterministic,
        schema_ref: "chat.planner_decision.v1",
        persistence_policy: :safe_metadata
      })

    assert {:ok, _spec} = PromptSpec.new(attrs)

    assert {:error, {:invalid_model_output_persistence_policy, :hash_only}} =
             PromptSpec.new(%{attrs | persistence_policy: :hash_only})

    assert {:error, {:invalid_model_output_role, :system}} =
             PromptSpec.new(%{attrs | role: :system})

    assert {:error, {:invalid_model_output_determinism, :deterministic}} =
             PromptSpec.new(%{attrs | determinism: :deterministic})
  end

  test "rejects json schema layers without a schema reference" do
    assert {:error, :json_schema_requires_schema_ref} =
             valid_attrs()
             |> Map.merge(%{
               id: "schema_layer",
               format: :json_schema,
               schema_ref: nil
             })
             |> PromptSpec.new()
  end

  defp valid_attrs do
    %{
      id: "planner_contract_initial",
      version: "phase_50_prompt_layers_v1",
      owner: "Chat.PromptBuilder",
      phase: :planner,
      tier: :stable,
      role: :system,
      format: :xml,
      determinism: :deterministic,
      priority: 10,
      token_cap: 1_200,
      persistence_policy: :hash_only,
      current_layer: "planner_contract"
    }
  end
end
