defmodule AgenticAssistantPlatformVe.Ecommerce.HttpClient do
  @behaviour AgenticAssistantPlatformVe.Ecommerce.Provider

  alias AgenticAssistantPlatformVe.Ecommerce.Connection
  alias AgenticAssistantPlatformVe.Ecommerce.Error
  alias AgenticAssistantPlatformVe.Ecommerce.Normalizer

  @base_path "/agentic-assistant-platform/v1"

  @impl true
  def health(%Connection{} = connection, opts \\ []) do
    get(connection, "/health", &Normalizer.normalize_health/1, opts)
  end

  @impl true
  def profile(%Connection{} = connection, opts \\ []) do
    get(connection, "/profile", &Normalizer.normalize_profile/1, opts)
  end

  @impl true
  def list_products(%Connection{} = connection, opts \\ []) do
    params =
      opts
      |> Keyword.take([:cursor, :updated_after])
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)

    get(
      connection,
      "/catalog/products",
      &Normalizer.normalize_product_page/1,
      Keyword.put(opts, :params, params)
    )
  end

  @impl true
  def get_product(%Connection{} = connection, external_id, opts \\ [])
      when is_binary(external_id) do
    get(
      connection,
      "/catalog/products/#{encode_path_segment(external_id)}",
      &Normalizer.normalize_product/1,
      opts
    )
  end

  @impl true
  def list_policies(%Connection{} = connection, opts \\ []) do
    get(connection, "/policies", &Normalizer.normalize_policies/1, opts)
  end

  @impl true
  def live_facts(%Connection{} = connection, products, opts \\ []) do
    with {:ok, products} <- Normalizer.normalize_live_fact_request(products) do
      body = %{
        "contract_version" => Normalizer.contract_version(),
        "products" => products
      }

      post(connection, "/live-facts", body, &Normalizer.normalize_live_facts/1, opts)
    end
  end

  defp get(connection, path, normalizer, opts) do
    connection
    |> request()
    |> Req.get(request_opts(path, opts))
    |> handle_response(normalizer)
  end

  defp post(connection, path, body, normalizer, opts) do
    connection
    |> request()
    |> Req.post(request_opts(path, opts) ++ [json: body])
    |> handle_response(normalizer)
  end

  defp request(%Connection{} = connection) do
    Req.new(
      base_url: connection.base_url,
      auth: {:bearer, connection.token},
      headers: [
        {"accept", "application/json"}
      ],
      receive_timeout: connection.receive_timeout,
      connect_options: [timeout: connection.connect_timeout],
      http_errors: :return,
      max_retries: 0
    )
  end

  defp request_opts(path, opts) do
    params = Keyword.get(opts, :params, [])

    [
      url: @base_path <> path,
      params: params
    ]
  end

  defp handle_response({:ok, %Req.Response{status: status, body: body}}, normalizer)
       when status >= 200 and status < 300 do
    normalizer.(body)
  end

  defp handle_response({:ok, %Req.Response{status: status}}, _normalizer) do
    {:error, Error.bad_status(status)}
  end

  defp handle_response({:error, %Req.TransportError{reason: reason}}, _normalizer) do
    if timeout_reason?(reason) do
      {:error, Error.timeout()}
    else
      {:error, Error.transport_failure(reason)}
    end
  end

  defp handle_response({:error, %Jason.DecodeError{}}, _normalizer) do
    {:error, Error.invalid_response(%{reason: "invalid_json"})}
  end

  defp handle_response({:error, error}, _normalizer) do
    {:error, Error.transport_failure(error)}
  end

  defp timeout_reason?(reason), do: reason in [:timeout, :recv_timeout, :etimedout]

  defp encode_path_segment(value) do
    value
    |> to_string()
    |> URI.encode(&URI.char_unreserved?/1)
  end
end
