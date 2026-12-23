defmodule EthSync.ProducerConsumerTest do
  @moduledoc false

  use ExUnit.Case, async: false

  import Tesla.Mock

  alias EthSync.{
    Block,
    Consumer,
    Decoder,
    Infura,
    Producer,
    Storage.Jsonl
  }

  setup do
    Application.put_env(:eth_sync, Infura,
      base_url: "https://infura.io",
      api_key: "test_api_key"
    )

    :ok
  end

  defp raw_block(number) do
    hex = "0x" <> Integer.to_string(number, 16)

    %{
      "number" => hex,
      "hash" => "0xhash_#{number}",
      "parentHash" => "0xhash_#{number - 1}",
      "timestamp" => "0x6553f100",
      "gasUsed" => "0x5208",
      "gasLimit" => "0x1c9c380",
      "transactions" => []
    }
  end

  describe "EthSync.Producer" do
    test "resolves :latest on startup and dispatches sequential blocks on demand" do
      mock_global(fn %{method: :post, body: body} ->
        case Jason.decode!(body) do
          %{"method" => "eth_blockNumber"} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => "0x10"})

          %{"method" => "eth_getBlockByNumber", "params" => ["0x10", true]} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(16)})

          %{"method" => "eth_getBlockByNumber", "params" => ["0x11", true]} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(17)})
        end
      end)

      producer = start_supervised!({Producer, [initial_block: :latest, name: nil]})

      assert {:noreply, [{:ok, %{"number" => "0x10"}}, {:ok, %{"number" => "0x11"}}], state} =
               Producer.handle_demand(2, :sys.get_state(producer).state)

      assert state.next_block == 18
      assert state.demand == 0
    end

    test "pauses at chain head on :block_not_found and resumes when polled" do
      test_pid = self()
      mined? = :atomics.new(1, [])

      mock_global(fn %{method: :post, body: body} ->
        case Jason.decode!(body) do
          %{"method" => "eth_getBlockByNumber", "params" => ["0x5", true]} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(5)})

          %{"method" => "eth_getBlockByNumber", "params" => ["0x6", true]} ->
            if :atomics.get(mined?, 1) == 1 do
              json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(6)})
            else
              send(test_pid, :hit_head)
              json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => nil})
            end
        end
      end)

      producer =
        start_supervised!({Producer, [initial_block: 5, poll_interval_ms: 20, name: nil]})

      _consumer =
        start_supervised!(
          Supervisor.child_spec(
            {Consumer,
             [
               name: nil,
               persist_fn: fn block ->
                 send(test_pid, {:received_block, block.number})
                 :ok
               end,
               subscribe_to: [{producer, max_demand: 1, min_demand: 0}]
             ]},
            restart: :temporary
          )
        )

      assert_receive {:received_block, 5}, 500
      assert_receive :hit_head, 500

      :atomics.put(mined?, 1, 1)
      assert_receive {:received_block, 6}, 500
    end

    @tag :tmp_dir
    test "resumes from last_block + 1 when :resume is configured", %{tmp_dir: tmp_dir} do
      jsonl_path = Path.join(tmp_dir, "checkpoint.jsonl")

      saved_block = %Block{
        number: 42,
        hash: "0x42",
        parent_hash: "0x41",
        timestamp: ~U[2026-12-16 12:00:00Z],
        gas_used: 21_000,
        gas_limit: 30_000_000,
        transactions: []
      }

      assert :ok = Jsonl.write_block(saved_block, jsonl_path)

      producer =
        start_supervised!({Producer, [initial_block: :resume, jsonl_path: jsonl_path, name: nil]})

      assert :sys.get_state(producer).state.next_block == 43
    end
  end

  describe "end-to-end Producer -> Consumer -> JSONL pipeline" do
    @tag :tmp_dir
    test "fetches, decodes, and persists blocks to a JSONL file", %{tmp_dir: tmp_dir} do
      jsonl_path = Path.join(tmp_dir, "e2e_blocks.jsonl")
      test_pid = self()
      decoder =
        start_supervised!(
          {Decoder, [name: nil, subscribe_to: [{producer, max_demand: 2, min_demand: 1}]]}
        )

      _consumer =
        start_supervised!(
          Supervisor.child_spec(
            {Consumer,
              [
                name: nil,
                persist_fn: persist_fn,
                subscribe_to: [{decoder, max_demand: 2, min_demand: 1}]
              ]},
              restart: :temporary
          )
        )

      mock_global(fn %{method: :post, body: body} ->
        case Jason.decode!(body) do
          %{"method" => "eth_getBlockByNumber", "params" => ["0x1", true]} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(1)})

          %{"method" => "eth_getBlockByNumber", "params" => ["0x2", true]} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(2)})

          %{"method" => "eth_getBlockByNumber", "params" => ["0x3", true]} ->
            json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => nil})
        end
      end)

      persist_fn = fn block ->
        result = Jsonl.write_block(block, jsonl_path)
        send(test_pid, {:persisted, block.number})
        result
      end

      producer =
        start_supervised!({Producer, [initial_block: 1, poll_interval_ms: 5_000, name: nil]})

      _consumer =
        start_supervised!(
          Supervisor.child_spec(
            {Consumer,
             [
               name: nil,
               persist_fn: persist_fn,
               subscribe_to: [{producer, max_demand: 2, min_demand: 1}]
             ]},
            restart: :temporary
          )
        )

      assert_receive {:persisted, 1}, 500
      assert_receive {:persisted, 2}, 500

      lines =
        jsonl_path
        |> File.read!()
        |> String.split("\n", trim: true)
        |> Enum.map(&Jason.decode!/1)

      assert Enum.map(lines, & &1["number"]) == [1, 2]
      assert Enum.map(lines, & &1["hash"]) == ["0xhash_1", "0xhash_2"]
    end

    test "retries transient HTTP 429 and network errors with exponential backoff" do
      test_pid = self()
      attempts = :counters.new(1, [])

      mock_global(fn %{method: :post, body: body} ->
        case Jason.decode!(body) do
          %{"method" => "eth_getBlockByNumber", "params" => ["0xA", true]} ->
            attempt = :counters.get(attempts, 1)
            :counters.add(attempts, 1, 1)
            send(test_pid, {:attempt, attempt + 1})

            case attempt do
              0 -> %Tesla.Env{status: 429, body: %{"error" => "rate limited"}}
              1 -> {:error, :timeout}
              _ -> json(%{"jsonrpc" => "2.0", "id" => "call_id", "result" => raw_block(10)})
            end
        end
      end)

      producer =
        start_supervised!(
          {Producer,
           [
             initial_block: 10,
             base_backoff_ms: 10,
             max_backoff_ms: 100,
             name: nil
           ]}
        )

      _consumer =
        start_supervised!(
          Supervisor.child_spec(
            {Consumer,
             [
               name: nil,
               persist_fn: fn block ->
                 send(test_pid, {:received_block, block.number})
                 :ok
               end,
               subscribe_to: [{producer, max_demand: 1, min_demand: 0}]
             ]},
            restart: :temporary
          )
        )

      assert_receive {:attempt, 1}, 500
      assert_receive {:attempt, 2}, 500
      assert_receive {:attempt, 3}, 500
      assert_receive {:received_block, 10}, 500
    end
  end
end
