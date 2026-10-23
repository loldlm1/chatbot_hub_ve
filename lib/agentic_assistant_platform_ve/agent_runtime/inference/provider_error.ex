defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProviderError do
  @moduledoc "Bounded failure categories; raw provider bodies never become agent errors."
  def classify(error), do: classify(error, 8)
  defp classify(_, 0), do: :provider_ineligible
  defp classify(%ReqLLM.Error.API.Stream{cause: cause}, depth), do: classify(cause, depth - 1)
  defp classify(%ReqLLM.Error.API.Timeout{}, _), do: :provider_timeout
  defp classify(:timeout, _), do: :provider_timeout
  defp classify(%{status: 429}, _), do: :provider_quota
  defp classify(%{status: 408}, _), do: :provider_timeout
  defp classify(%{status: 401}, _), do: :provider_authentication
  defp classify(%{status: 403}, _), do: :provider_permission
  defp classify(%{status: status}, _) when status in 500..599, do: :provider_unavailable
  defp classify(%{reason: :timeout}, _), do: :provider_timeout

  defp classify(%{reason: reason}, _)
       when reason in [:closed, :econnrefused, :nxdomain, :enetunreach],
       do: :provider_unavailable

  defp classify(%ReqLLM.Error.API.Request{cause: cause}, depth) when not is_nil(cause),
    do: classify(cause, depth - 1)

  defp classify(reason, _)
       when reason in [
              :provider_quota,
              :provider_timeout,
              :provider_authentication,
              :provider_permission,
              :provider_unavailable,
              :provider_ineligible
            ],
       do: reason

  defp classify(_, _), do: :provider_ineligible

  def outcome(:provider_quota), do: :quota
  def outcome(:provider_timeout), do: :timeout
  def outcome(:provider_unavailable), do: :unavailable
  def outcome(:provider_authentication), do: :authentication
  def outcome(:provider_permission), do: :permission
  def outcome(_), do: :ineligible
end
