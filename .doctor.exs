%Doctor.Config{
  ignore_modules: [
    ~r/^Inspect\./,
    ~r/^AgenticAssistantPlatformVe\.(Ecommerce|LLM)\.MockProvider$/,
    ~r/^AgenticAssistantPlatformVe\.PostgrexTypes$/
  ],
  ignore_paths: [
    ~r|^lib/agentic_assistant_platform_ve_web/|,
    ~r|^lib/mix/tasks/|,
    ~r|^test/|
  ],
  min_module_doc_coverage: 0,
  min_module_spec_coverage: 0,
  min_overall_doc_coverage: 4,
  min_overall_moduledoc_coverage: 19,
  min_overall_spec_coverage: 4,
  exception_moduledoc_required: false,
  reporter: Doctor.Reporters.Summary,
  struct_type_spec_required: false
}
