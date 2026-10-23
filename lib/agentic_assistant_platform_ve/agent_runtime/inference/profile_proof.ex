defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProfileProof do
  @moduledoc "Completed inference is bound to the current exact selection and credential version."

  def digest(selection) do
    :crypto.hash(
      :sha256,
      :erlang.term_to_binary(
        {selection["model"], selection["reasoning"], selection["context_window"]}
      )
    )
  end

  def valid?(connection, profile) do
    selection = connection.selections[profile]
    proof = connection.proofs[profile]

    is_map(selection) and is_map(proof) and proof["completed"] == true and
      proof["auth_version"] == connection.auth_version and
      proof["selection_digest"] == Base.encode16(digest(selection), case: :lower) and
      is_binary(selection["model"]) and is_binary(selection["reasoning"]) and
      is_integer(selection["context_window"]) and selection["context_window"] > 0
  end
end
