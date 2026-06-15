defmodule AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.Audit
  alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog
  alias AgenticAssistantPlatformVe.Widget
  alias AgenticAssistantPlatformVe.Workers.OpenRouterRouteCleanupWorker

  test "enqueue/2 inserts a unique cleanup job" do
    route_id = "openrouter/example/cleanup-enqueue"

    assert {:ok, job} = OpenRouterRouteCleanupWorker.enqueue(route_id)
    assert job.queue == "default"
    assert job.args["route_id"] == route_id
  end

  test "model disable enqueues route cleanup" do
    route_id = validated_route!("example/cleanup-disable-enqueue")
    model_id = String.replace_prefix(route_id, "openrouter/", "")

    assert {:ok, _disabled} = OpenRouterCatalog.disable_model(model_id)

    assert_enqueued(worker: OpenRouterRouteCleanupWorker, args: %{"route_id" => route_id})
  end

  test "perform/1 removes disabled route while preserving remaining order and logs audit" do
    route_id = validated_route!("example/cleanup-preserve-order")
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, _settings} =
             Widget.update_settings(scope, settings, %{
               live_llm_routes: [
                 "openrouter/openai/gpt-oss-20b",
                 route_id,
                 "openrouter/openai/gpt-oss-120b"
               ]
             })

    model_id = String.replace_prefix(route_id, "openrouter/", "")
    {:ok, _disabled} = OpenRouterCatalog.disable_model(model_id)

    assert :ok = perform_job(OpenRouterRouteCleanupWorker, %{"route_id" => route_id})

    settings = Widget.get_settings(scope)

    assert settings.live_llm_routes == [
             "openrouter/openai/gpt-oss-20b",
             "openrouter/openai/gpt-oss-120b"
           ]

    [event] =
      Audit.list_events(tenant_id: scope.tenant_id, action: "system.openrouter_route_cleanup")

    assert event.target_type == "widget_settings"
    assert event.target_id == to_string(settings.id)
    assert event.metadata["removed_route_id"] == route_id
    assert event.metadata["ordered_route_count"] == 2
  end

  test "perform/1 replaces an empty route list with the current global default order" do
    route_id = validated_route!("example/cleanup-default-routes")
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, _settings} =
             Widget.update_settings(scope, settings, %{live_llm_routes: [route_id]})

    model_id = String.replace_prefix(route_id, "openrouter/", "")
    {:ok, _disabled} = OpenRouterCatalog.disable_model(model_id)

    assert :ok = perform_job(OpenRouterRouteCleanupWorker, %{"route_id" => route_id})

    assert Widget.get_settings(scope).live_llm_routes == OpenRouterCatalog.default_route_ids()
  end

  test "perform/1 is idempotent once tenants no longer reference the route" do
    route_id = validated_route!("example/cleanup-idempotent")
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, _settings} =
             Widget.update_settings(scope, settings, %{live_llm_routes: [route_id]})

    model_id = String.replace_prefix(route_id, "openrouter/", "")
    {:ok, _disabled} = OpenRouterCatalog.disable_model(model_id)

    assert :ok = perform_job(OpenRouterRouteCleanupWorker, %{"route_id" => route_id})
    assert :ok = perform_job(OpenRouterRouteCleanupWorker, %{"route_id" => route_id})

    assert [_event] =
             Audit.list_events(
               tenant_id: scope.tenant_id,
               action: "system.openrouter_route_cleanup"
             )
  end

  defp validated_route!(model_id) do
    model_id = "#{model_id}-#{System.unique_integer([:positive])}"

    {:ok, model} =
      OpenRouterCatalog.add_model(model_id,
        enqueue_validation?: false,
        capabilities: %{
          "reasoning" => true,
          "tools" => true,
          "tool_choice" => true,
          "structured_outputs" => true,
          "response_format" => true
        }
      )

    {:ok, %{model: validating}} = OpenRouterCatalog.start_validation(model)
    {:ok, %{model: validated}} = OpenRouterCatalog.mark_validated(validating)
    "openrouter/#{validated.model_id}"
  end
end
