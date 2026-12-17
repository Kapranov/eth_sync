defmodule EthSync.InfuraTest do
  @moduledoc false

  use ExUnit.Case, async: true

  import Tesla.Mock

  alias EthSync.Infura

  setup do
    Application.put_env(:eth_sync, Infura,
      base_url: "https://infura.io",
      api_key: "test_api_key"
    )

    :ok
  end

  describe "to_hex/1" do
    test "converts decimal integers to 0x-prefixed hex strings" do
      assert Infura.to_hex(0) == "0x0"
      assert Infura.to_hex(16) == "0x10"
      assert Infura.to_hex(255) == "0xFF"
    end
  end

  describe "latest_block_number/1" do
    test "returns the decoded latest block number" do
      mock(fn %{method: :post, url: "https://infura.io/test_api_key", body: body} ->
        assert Jason.decode!(body) == %{
                 "jsonrpc" => "2.0",
                 "id" => "call_id",
                 "method" => "eth_blockNumber",
                 "params" => []
               }

        json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => "0x10d4f"})
      end)

      assert {:ok, 68_943} = Infura.latest_block_number()
    end

    test "returns {:error, :invalid_block_number} on malformed hex" do
      mock(fn %{method: :post} ->
        json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => "not_hex"})
      end)

      assert {:error, :invalid_block_number} = Infura.latest_block_number()
    end

    test "propagates transport errors" do
      mock(fn %{method: :post} ->
        {:error, :timeout}
      end)

      assert {:error, :timeout} = Infura.latest_block_number()
    end
  end

  describe "get_block/2" do
    test "returns {:ok, block} when the block exists" do
      block_payload = %{"number" => "0x10", "hash" => "0xabc123", "transactions" => []}

      mock(fn %{method: :post, body: body} ->
        assert Jason.decode!(body) == %{
                 "jsonrpc" => "2.0",
                 "id" => "call_id",
                 "method" => "eth_getBlockByNumber",
                 "params" => ["0x10", true]
               }

        json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => block_payload})
      end)

      assert {:ok, ^block_payload} = Infura.get_block(16)
    end

    test "returns {:error, :block_not_found} when result is nil" do
      mock(fn %{method: :post} ->
        json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => nil})
      end)

      assert {:error, :block_not_found} = Infura.get_block(999_999_999)
    end

    test "propagates network errors" do
      mock(fn %{method: :post} ->
        {:error, :econnrefused}
      end)

      assert {:error, :econnrefused} = Infura.get_block(16)
    end
  end
end
