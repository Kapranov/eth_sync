defmodule EthSync.BlockTest do
  @moduledoc false

  use ExUnit.Case, async: true

  alias EthSync.Block

  describe "from_rpc/1" do
    test "decodes hex block fields and full transaction objects" do
      raw_block = %{
        "number" => "0x10",
        "hash" => "0xblockhash",
        "parentHash" => "0xparenthash",
        "timestamp" => "0x6553f100",
        "gasUsed" => "0x5208",
        "gasLimit" => "0x1c9c380",
        "transactions" => [
          %{
            "hash" => "0xtxhash1",
            "from" => "0xfromaddr",
            "to" => "0xtoaddr",
            "value" => "0xde0b6b3a7640000",
            "nonce" => "0x2a",
            "gas" => "0x5208",
            "gasPrice" => "0x3b9aca00",
            "input" => "0x"
          }
        ]
      }

      block = Block.from_rpc(raw_block)

      assert %Block{
               number: 16,
               hash: "0xblockhash",
               parent_hash: "0xparenthash",
               timestamp: ~U[2023-11-14 22:13:20Z],
               gas_used: 21_000,
               gas_limit: 30_000_000,
               transactions: [tx]
             } = block

      assert tx == %{
               hash: "0xtxhash1",
               from: "0xfromaddr",
               to: "0xtoaddr",
               value_wei: 1_000_000_000_000_000_000,
               nonce: 42,
               gas: 21_000,
               gas_price: 1_000_000_000,
               input: "0x"
             }
    end

    test "handles hash-only transaction lists and missing/invalid hex fields" do
      raw_block = %{
        "number" => "0x1",
        "hash" => "0xhash",
        "parentHash" => nil,
        "timestamp" => nil,
        "gasUsed" => "invalid",
        "gasLimit" => "0x0",
        "transactions" => ["0xtxhash_only"]
      }

      block = Block.from_rpc(raw_block)

      assert block.number == 1
      assert block.timestamp == nil
      assert block.gas_used == nil
      assert block.gas_limit == 0
      assert block.transactions == [%{hash: "0xtxhash_only"}]
    end
  end
end
