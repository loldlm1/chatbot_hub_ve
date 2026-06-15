defmodule AgenticAssistantPlatformVe.Ecommerce.Error do
  @type type ::
          :unauthorized
          | :forbidden
          | :not_found
          | :timeout
          | :transport_failure
          | :bad_status
          | :invalid_response
          | :malformed_payload
          | :unsupported_contract_version

  @type t :: %__MODULE__{
          type: type(),
          message: String.t(),
          status: pos_integer() | nil,
          details: map()
        }

  @known_types ~w(
    unauthorized
    forbidden
    not_found
    timeout
    transport_failure
    bad_status
    invalid_response
    malformed_payload
    unsupported_contract_version
  )a

  @enforce_keys [:type, :message]
  defstruct [:type, :message, :status, details: %{}]

  def new(type, opts \\ []) when type in @known_types do
    %__MODULE__{
      type: type,
      message: Keyword.get(opts, :message, default_message(type)),
      status: Keyword.get(opts, :status),
      details: Keyword.get(opts, :details, %{})
    }
  end

  def unauthorized, do: new(:unauthorized, status: 401)
  def forbidden, do: new(:forbidden, status: 403)
  def not_found, do: new(:not_found, status: 404)
  def timeout, do: new(:timeout)

  def transport_failure(reason) do
    new(:transport_failure, details: %{reason: safe_reason(reason)})
  end

  def bad_status(status) do
    case status do
      401 -> unauthorized()
      403 -> forbidden()
      404 -> not_found()
      status -> new(:bad_status, status: status, details: %{status: status})
    end
  end

  def invalid_response(details \\ %{}) do
    new(:invalid_response, details: Map.new(details))
  end

  def malformed_payload(details \\ %{}) do
    new(:malformed_payload, details: Map.new(details))
  end

  def unsupported_contract_version(contract_version) do
    new(:unsupported_contract_version, details: %{contract_version: contract_version})
  end

  defp default_message(:unauthorized), do: "provider request was unauthorized"
  defp default_message(:forbidden), do: "provider request was forbidden"
  defp default_message(:not_found), do: "provider resource was not found"
  defp default_message(:timeout), do: "provider request timed out"
  defp default_message(:transport_failure), do: "provider transport failed"
  defp default_message(:bad_status), do: "provider returned an unexpected status"
  defp default_message(:invalid_response), do: "provider returned an invalid response"
  defp default_message(:malformed_payload), do: "provider payload was malformed"

  defp default_message(:unsupported_contract_version),
    do: "provider contract version is not supported"

  defp safe_reason(reason) when is_atom(reason), do: reason
  defp safe_reason(reason) when is_binary(reason), do: reason
  defp safe_reason(%{__struct__: module}), do: module |> Module.split() |> Enum.join(".")
  defp safe_reason(reason), do: inspect(reason)
end
