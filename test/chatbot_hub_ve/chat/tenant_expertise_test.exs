defmodule ChatbotHubVe.Chat.TenantExpertiseTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.TenantExpertise
  alias ChatbotHubVe.Tenants.AssistantProfile

  test "compiles renamed expertise fields into Spanish Markdown without operator notes" do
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

    assert prompt =~ "# Contexto Experto Del Tenant"
    assert prompt =~ "- Dominio: Ferreteria y herramientas"
    assert prompt =~ "- Clientes: hogares; contratistas"
    assert prompt =~ "- Trabajos frecuentes: reparar fugas; fijar objetos"
    assert prompt =~ "- Lenguaje del cliente:"
    assert prompt =~ "- Dimensiones de seleccion: medida; material; uso interior/exterior"
    assert prompt =~ "- Politica de desambiguacion:"
    assert prompt =~ "- Limites del nicho:"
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

    assert prompt =~ "# Contexto De Planificacion Del Tenant"
    assert prompt =~ "- Dominio: Ferreteria"
    assert prompt =~ "- Trabajos frecuentes: obra liviana"
    assert prompt =~ "- Lenguaje del cliente: tolerar errores ortograficos"
    assert prompt =~ "- Dimensiones de seleccion: medida"
    assert prompt =~ "- Politica de desambiguacion: confirmar medida cuando falte"
    refute prompt =~ "contratistas"
    refute prompt =~ "garantia"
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

    assert preview.content =~ "# Contexto Experto Del Tenant"
    assert preview.character_count <= 120
    assert preview.token_estimate > 0
    assert preview.truncated?

    assert Enum.map(preview.warnings, & &1.code) == [
             "keyword_list_language_guidance",
             "repeated_profile_terms",
             "product_facts_in_expertise"
           ]
  end
end
