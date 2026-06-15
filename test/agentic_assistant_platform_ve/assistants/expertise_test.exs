defmodule AgenticAssistantPlatformVe.Assistants.ExpertiseTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Assistants.Expertise
  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile

  test "compiles tenant assistant expertise without operator notes or product facts" do
    profile = %ExpertiseProfile{
      enabled: true,
      store_domain: "Ferreteria y herramientas",
      customer_segments: ["hogares", "contratistas"],
      jobs_to_be_done: ["reparar fugas", "fijar objetos"],
      language_guidance: ["interpretar terminos tecnicos incompletos"],
      selection_dimensions: ["medida", "material"],
      disambiguation_policy: ["preguntar solo si el dato cambia la recomendacion"],
      niche_boundaries: ["no inferir compatibilidad electrica sin evidencia"],
      operator_notes: "Nota interna que no debe ir al prompt"
    }

    prompt = Expertise.compile(profile)

    assert prompt =~ "<nicho_del_asistente>"
    assert prompt =~ "<store_domain>Ferreteria y herramientas</store_domain>"
    assert prompt =~ "<segment>hogares</segment>"
    assert prompt =~ "<job>reparar fugas</job>"
    assert prompt =~ "<guidance>interpretar terminos tecnicos incompletos</guidance>"
    assert prompt =~ "<politica_del_nicho>"
    refute prompt =~ "Nota interna"
    refute prompt =~ "No inventes stock"
  end

  test "compiles organization assistant planner expertise with bounded fields" do
    profile = %ExpertiseProfile{
      enabled: true,
      store_domain: "Mall multi-tienda",
      customer_segments: ["familias"],
      jobs_to_be_done: ["comparar tiendas por categoria"],
      language_guidance: ["tolerar venezolanismos e incompletitud"],
      selection_dimensions: ["categoria", "disponibilidad reportada"],
      disambiguation_policy: ["preguntar categoria cuando falte"],
      niche_boundaries: ["no mezclar catalogos fuera del alcance"],
      operator_notes: "Solo owners"
    }

    prompt = Expertise.compile_for_planner(profile)

    assert prompt =~ "<store_domain>Mall multi-tienda</store_domain>"
    assert prompt =~ "<job>comparar tiendas por categoria</job>"
    assert prompt =~ "<guidance>tolerar venezolanismos e incompletitud</guidance>"
    assert prompt =~ "<dimension>categoria</dimension>"
    assert prompt =~ "<boundary>no mezclar catalogos fuera del alcance</boundary>"
    refute prompt =~ "familias"
    refute prompt =~ "Solo owners"
  end

  test "preview reports trimming and safety warnings" do
    profile = %ExpertiseProfile{
      enabled: true,
      store_domain: "Ferreteria",
      language_guidance: ["rosca", "calibre", "amperaje", "capacidad"],
      selection_dimensions: ["medida", "medida"],
      jobs_to_be_done: ["precio 10 usd del producto exacto"],
      disambiguation_policy: ["no uses html ni repitas reglas globales"]
    }

    preview = Expertise.preview(profile, character_budget: 120)

    assert preview.content =~ "<nicho_del_asistente>"
    assert preview.character_count <= 120
    assert preview.token_estimate > 0
    assert preview.truncated?

    assert Enum.map(preview.warnings, & &1.code) == [
             "keyword_list_language_guidance",
             "repeated_profile_terms",
             "product_facts_in_expertise",
             "global_rules_repeated"
           ]
  end
end
