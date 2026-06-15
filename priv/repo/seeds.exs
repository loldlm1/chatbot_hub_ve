# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
# The seed is intentionally limited to platform-level LLM model catalog data.
# It does not create owners, tenants, widget tokens, e-commerce connections,
# conversations, transcripts, usage events, or synthetic dashboard history.

AgenticAssistantPlatformVe.Seeds.run()
|> AgenticAssistantPlatformVe.Seeds.print_summary()
