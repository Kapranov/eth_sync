defmodule EthSync.Infura do
  @moduledoc false

  @name __MODULE__

  @doc """
  Builds a Tesla client for Infura JSON-RPC requests
  """
  def client do
    config = Application.fetch_env!(:eth_sync, @name)
    base_url = Keyword.fetch!(config, :base_url)
    api_key = Keyword.fetch!(config, :api_key)

    middleware = [
      {Tesla.Middleware.BaseUrl, "#{String.trim_trailing(base_url, "/")}/#{api_key}"},
      {Tesla.Middleware.JSON, decode_content_types: ["text/plain; charset=utf-8"]}
    ]

    Tesla.client(middleware)
  end

  @doc """
  Fetches the current latest block number as an integer
  """
  def latest_block_number(client \\ client()) do
    with {:ok, "0x" <> hex} <- call(client, :eth_blockNumber, []),
         {number, ""} <- Integer.parse(hex, 16) do
      {:ok, number}
    else
      {:error, _} = error -> error
      _ -> {:error, :invalid_block_number}
    end
  end

  @doc """
  Get an entire block
  """
  def get_block(client \\ client(), number) do
    case call(client, :eth_getBlockByNumber, [to_hex(number), true]) do
      {:ok, nil} -> {:error, :block_not_found}
      error -> error
    end
  end

  @doc """
  Converts integer values to hex strings
  """
  def to_hex(decimal), do: "0x" <> Integer.to_string(decimal, 16)

  @doc """
  Sends a JSON-RPC call to the server
  """
  def call(client \\ client(), method, params) do
    case Tesla.post(client, "", %{jsonrpc: "2.0", id: "call_id", method: method, params: params}) do
      {:ok, %Tesla.Env{status: 200, body: %{"result" => result}}} ->
        {:ok, result}

      {:ok, %Tesla.Env{status: 200, body: %{"error" => error}}} ->
        {:error, {:rpc_error, error}}

      {:ok, %Tesla.Env{status: status, body: body}} ->
        {:error, {:http_error, status, body}}

      {:error, _} = error ->
        error
    end
  end
end
