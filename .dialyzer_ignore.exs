# Elixir 1.18.4 / OTP 28 inlines MapSet literals and Ecto.Multi defaults,
# losing opaque provenance despite exclusive use of their public APIs.
# https://github.com/elixir-lang/elixir/issues/14576
# https://github.com/elixir-lang/elixir/issues/14837
# Exact raw warning locations only; other opacity/type checks remain enabled.
# list_unused_filters: true fails stale entries: remove/review them when the
# pinned toolchain or source changes. Never refresh this list from all findings.
[
  {"lib/agentic_assistant_platform_ve/agentic_workflows.ex", :call_without_opaque, {99, 13}},
  {"lib/agentic_assistant_platform_ve/agentic_workflows.ex", :call_without_opaque, {893, 13}},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/artifact_safety.ex", :call_without_opaque,
   57},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/assignment_revocation.ex",
   :call_without_opaque, {31, 13}},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/edge_predicate.ex", :call_without_opaque,
   129},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy.ex",
   :call_without_opaque, 184},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex",
   :call_without_opaque, {608, 24}},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex", :call_with_opaque,
   {609, 60}},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/runtime/rollback_trigger.ex",
   :call_without_opaque, 130},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex", :call_without_opaque,
   153},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/schema_validator.ex",
   :call_without_opaque, 116},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/simulation/replay.ex",
   :call_without_opaque, 90},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/simulation/replay.ex",
   :call_without_opaque, 305},
  {"lib/agentic_assistant_platform_ve/agentic_workflows/simulation/replay.ex",
   :call_without_opaque, 328},
  {"lib/agentic_assistant_platform_ve/assistants.ex", :call_without_opaque, {240, 13}},
  {"lib/agentic_assistant_platform_ve/assistants.ex", :call_without_opaque, {287, 13}},
  {"lib/agentic_assistant_platform_ve/organization_widget.ex", :call_without_opaque, {596, 30}},
  {"lib/agentic_assistant_platform_ve/organizations/widget_key.ex", :call_without_opaque,
   {104, 55}}
]
