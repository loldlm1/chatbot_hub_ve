# Script for populating the database. You can run it as:
#
#     mix run priv/repo/seeds.exs
#
# The seed is intentionally limited to production-like operational baseline
# data. It does not create conversations, transcripts, usage events, or
# synthetic dashboard history.

ChatbotHubVe.Seeds.run()
|> ChatbotHubVe.Seeds.print_summary()
