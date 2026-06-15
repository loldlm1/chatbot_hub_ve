defmodule AgenticAssistantPlatformVe.Chat.TenantExpertiseTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.TenantExpertise
  alias AgenticAssistantPlatformVe.Tenants.AssistantProfile

  test "compiles renamed expertise fields into XML without operator notes" do
    profile = %AssistantProfile{
      enabled: true,
      store_domain: "Ferreteria y herramientas",
      customer_segments: ["hogares", "contratistas"],
      jobs_to_be_done: ["reparar fugas", "fijar objetos"],
      language_guidance: ["interpretar terminos tecnicos incompletos como compatibilidad"],
      selection_dimensions: ["medida", "material", "uso interior/exterior"],
      disambiguation_policy: ["preguntar solo si el dato cambia la recomendacion"],
      niche_boundaries: ["no inferir compatibilidad electrica sin evidencia"],
      operator_notes: "Nota interna que no debe ir al prompt"
    }

    prompt = TenantExpertise.compile(profile)

    assert prompt =~ "<nicho_del_asistente>"
    assert prompt =~ "<store_domain>Ferreteria y herramientas</store_domain>"
    assert prompt =~ "<customer_segments>"
    assert prompt =~ "<segment>hogares</segment>"
    assert prompt =~ "<segment>contratistas</segment>"
    assert prompt =~ "<jobs_to_be_done>"
    assert prompt =~ "<job>reparar fugas</job>"
    assert prompt =~ "<job>fijar objetos</job>"
    assert prompt =~ "<language_guidance>"
    assert prompt =~ "interpretar terminos tecnicos incompletos"
    assert prompt =~ "<selection_dimensions>"
    assert prompt =~ "<dimension>medida</dimension>"
    assert prompt =~ "<dimension>material</dimension>"
    assert prompt =~ "<dimension>uso interior/exterior</dimension>"
    assert prompt =~ "<disambiguation_policy>"
    assert prompt =~ "<niche_boundaries>"
    assert prompt =~ "<politica_del_nicho>"
    refute prompt =~ "Nota interna"
    refute prompt =~ "No inventes stock"
  end

  test "planner expertise uses only intent interpretation fields" do
    profile = %AssistantProfile{
      enabled: true,
      store_domain: "Ferreteria",
      customer_segments: ["contratistas"],
      jobs_to_be_done: ["obra liviana"],
      language_guidance: ["tolerar errores ortograficos"],
      selection_dimensions: ["medida"],
      disambiguation_policy: ["confirmar medida cuando falte"],
      niche_boundaries: ["no inferir garantia"],
      operator_notes: "solo admin"
    }

    prompt = TenantExpertise.compile_for_planner(profile)

    assert prompt =~ "<nicho_del_asistente>"
    assert prompt =~ "<store_domain>Ferreteria</store_domain>"
    assert prompt =~ "<jobs_to_be_done>"
    assert prompt =~ "<job>obra liviana</job>"
    assert prompt =~ "<language_guidance>"
    assert prompt =~ "<guidance>tolerar errores ortograficos</guidance>"
    assert prompt =~ "<selection_dimensions>"
    assert prompt =~ "<dimension>medida</dimension>"
    assert prompt =~ "<disambiguation_policy>"
    assert prompt =~ "<rule>confirmar medida cuando falte</rule>"
    refute prompt =~ "contratistas"
    assert prompt =~ "<boundary>no inferir garantia</boundary>"
    refute prompt =~ "solo admin"
  end

  test "preview reports size, trimming, and advisory warnings without raw dynamic data" do
    profile = %AssistantProfile{
      enabled: true,
      store_domain: "Ferreteria",
      language_guidance: ["rosca", "calibre", "amperaje", "capacidad"],
      selection_dimensions: ["medida", "medida"],
      jobs_to_be_done: ["precio 10 usd del producto exacto"]
    }

    preview = TenantExpertise.preview(profile, character_budget: 120)

    assert preview.content =~ "<nicho_del_asistente>"
    assert preview.character_count <= 120
    assert preview.token_estimate > 0
    assert preview.truncated?

    assert Enum.map(preview.warnings, & &1.code) == [
             "keyword_list_language_guidance",
             "repeated_profile_terms",
             "product_facts_in_expertise"
           ]
  end

  test "warnings keep global policy and provider concerns out of tenant expertise" do
    profile = %AssistantProfile{
      enabled: true,
      store_domain: "Ferreteria",
      language_guidance: [
        "no uses html ni repitas reglas globales",
        "provider retry y credencial nunca van aqui"
      ],
      niche_boundaries: ["reparacion domestica"]
    }

    assert [%{code: "global_rules_repeated"}] = TenantExpertise.warnings(profile)
  end
end
