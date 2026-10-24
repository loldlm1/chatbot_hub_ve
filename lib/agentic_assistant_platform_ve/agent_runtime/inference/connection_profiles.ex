defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionProfiles do
  @moduledoc "Exact account discovery and profile selection; neither supplies inference proof."
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    ModelCatalog,
    OAuthHTTP,
    ProfileProof
  }

  def discover(ref, scope, id, client \\ OAuthHTTP, opts \\ []) do
    with {:ok, connection} <- Connections.snapshot(ref, scope, id),
         :ok <- expected_version(connection, opts),
         true <- connection.provider == "openai",
         {:ok, models} <- client.models(Jason.decode!(connection.encrypted_credentials)),
         {:ok, models} <- ModelCatalog.normalize(models) do
      Connections.configure(ref, scope, id, connection.auth_version, fn current ->
        {selections, proofs} = retain_profiles(current, models)
        candidate = struct(current, selections: selections, proofs: proofs)

        status =
          if Enum.any?(["storefront", "admin"], &ProfileProof.valid?(candidate, &1)),
            do: "ready",
            else: "pending_proof"

        {:ok,
         %{catalog: %{"models" => models}, selections: selections, proofs: proofs, status: status}}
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

          proofs =
            if selection == current.selections[profile] and ProfileProof.valid?(current, profile),
              do: current.proofs,
              else: Map.delete(current.proofs, profile)

          changes = %{
            selections: Map.put(current.selections, profile, selection),
            proofs: proofs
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

  defp expected_version(connection, opts) do
    if Keyword.get(opts, :expected_version, connection.auth_version) == connection.auth_version,
      do: :ok,
      else: {:error, :stale_provider_registration}
  end

  defp retain_profiles(current, models) do
    Enum.reduce(["storefront", "admin"], {%{}, %{}}, fn profile, {selections, proofs} ->
      with selection when is_map(selection) <- current.selections[profile],
           {:ok, selected} <-
             ModelCatalog.select(models, selection["model"], selection["reasoning"]),
           true <- selected.context_window == selection["context_window"] do
        proofs =
          if ProfileProof.valid?(current, profile),
            do: Map.put(proofs, profile, current.proofs[profile]),
            else: proofs

        {Map.put(selections, profile, selection), proofs}
      else
        _ -> {selections, proofs}
      end
    end)
  end
end
