# Elixir 1.19.6 / OTP 28.5.0.8 still inlines some Ecto.Multi defaults,
# losing opaque provenance despite exclusive use of their public APIs.
# https://github.com/elixir-lang/elixir/issues/14576
# https://github.com/elixir-lang/elixir/issues/14837
# Exact raw warning locations only; other opacity/type checks remain enabled.
# list_unused_filters: true fails stale entries: remove/review them when the
# pinned toolchain or source changes. Never refresh this list from all findings.
[
  {"lib/agentic_assistant_platform_ve/assistants.ex", :call_without_opaque, {240, 13}},
  {"lib/agentic_assistant_platform_ve/assistants.ex", :call_without_opaque, {287, 13}}
]
