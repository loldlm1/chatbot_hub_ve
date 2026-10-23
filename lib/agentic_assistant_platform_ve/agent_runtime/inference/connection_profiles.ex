defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionProfiles do
  @moduledoc "Exact account discovery and profile selection; neither supplies inference proof."
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    ModelCatalog,
    OAuthHTTP,
    ProfileProof
  }

  def discover(ref, scope, id, client \\ OAuthHTTP) do
    with {:ok, connection} <- Connections.snapshot(ref, scope, id),
         true <- connection.provider == "openai",
         {:ok, models} <- client.models(Jason.decode!(connection.encrypted_credentials)),
         {:ok, models} <- safe_catalog(models) do
      Connections.configure(ref, scope, id, connection.auth_version, fn _ ->
        {:ok,
         %{catalog: %{"models" => models}, selections: %{}, proofs: %{}, status: "pending_proof"}}
      end)
    else
      false -> {:error, :fallback_admission_required}
      {:error, _} = error -> error
      _ -> {:error, :invalid_model_catalog}
    end
  rescue
    _ -> {:error, :provider_unavailable}
  end

  def select(ref, scope, id, profile, model, reasoning) when profile in ["storefront", "admin"] do
    with {:ok, connection} <- Connections.snapshot(ref, scope, id) do
      Connections.configure(ref, scope, id, connection.auth_version, fn current ->
        with {:ok, selection} <-
               ModelCatalog.select(current.catalog["models"] || [], model, reasoning) do
          selection = Map.new(selection, fn {key, value} -> {to_string(key), value} end)

          changes = %{
            selections: Map.put(current.selections, profile, selection),
            proofs: Map.delete(current.proofs, profile)
          }

          candidate = struct(current, changes)

          status =
            if Enum.any?(["storefront", "admin"], &ProfileProof.valid?(candidate, &1)),
              do: "ready",
              else: "pending_proof"

          {:ok, Map.put(changes, :status, status)}
        end
      end)
    end
  end

  def select(_, _, _, _, _, _), do: {:error, :invalid_profile}

  defp safe_catalog(models) when is_list(models) and length(models) <= 2048 do
    safe =
      Enum.map(models, fn model ->
        if is_map(model),
          do:
            Map.take(
              model,
              ~w(slug display_name visibility supports_tools reasoning_efforts context_window)
            ),
          else: %{}
      end)

    if byte_size(Jason.encode!(safe)) <= 1_048_576 and
         Enum.all?(safe, fn model ->
           is_binary(model["slug"]) and byte_size(model["slug"]) in 1..256
         end), do: {:ok, safe}, else: {:error, :invalid_model_catalog}
  end

  defp safe_catalog(_), do: {:error, :invalid_model_catalog}
end
