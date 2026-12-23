defmodule EthSync.KafkaConsumer do
  @moduledoc false
  use GenStage
  require Logger

  alias EthSync.Block

  @client :eth_sync_kafka
  @blocks_topic "eth.blocks"
  @txs_topic "eth.transactions"

  @spec start_link(any()) :: :ignore | {:error, any()} | {:ok, pid()}
  def start_link(opts \\ []) do
    GenStage.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  @spec init(keyword()) :: {:consumer, %{}, [{:subscribe_to, any()}, ...]}
  def init(opts) do
    endpoints =
      Application.get_env(:eth_sync, :kafka_endpoints, [{"localhost", 9092}])

    client_config = [
      auto_start_producers: true,
      reconnect_cool_down_seconds: 5,
      default_producer_config: [
        required_acks: -1,
        compression: :gzip
      ]
    ]

    case :brod.start_client(endpoints, @client, client_config) do
      :ok -> :ok
      {:error, {:already_started, _pid}} -> :ok
      {:error, reason} -> Logger.error("[Kafka] Failed to start client: #{inspect(reason)}")
    end

    subscribe_to =
      Keyword.get(opts, :subscribe_to, [{EthSync.Decoder, max_demand: 20, min_demand: 5}])

    {:consumer, %{}, subscribe_to: subscribe_to}
  end

  @impl true
  @spec handle_events(any(), any(), any()) :: {:noreply, [], any()}
  def handle_events(blocks, _from, state) do
    Enum.each(blocks, &publish_block/1)
    {:noreply, [], state}
  end

  defp publish_block(%Block{} = block) do
    block_key = Integer.to_string(block.number)

    block_payload =
      block
      |> Map.from_struct()
      |> Map.put(:tx_count, length(block.transactions))
      |> Map.delete(:transactions)
      |> Jason.encode!()

    case :brod.produce_sync(@client, @blocks_topic, :hash, block_key, block_payload) do
      :ok ->
        publish_transactions(block)
        Logger.info("[Kafka] Published block ##{block.number} (#{length(block.transactions)} txs)")

      {:error, reason} ->
        Logger.error("[Kafka] Failed to publish block ##{block.number}: #{inspect(reason)}")
    end
  end

  defp publish_transactions(%Block{transactions: txs} = block) do
    Enum.each(txs, fn tx ->
      tx_map = if is_struct(tx), do: Map.from_struct(tx), else: tx
      tx_hash = Map.get(tx_map, :hash) || Map.get(tx_map, "hash") || ""

      tx_payload =
        tx_map
        |> Map.put(:block_number, block.number)
        |> Map.put(:block_timestamp, block.timestamp)
        |> Jason.encode!()

      case :brod.produce_sync(@client, @txs_topic, :hash, tx_hash, tx_payload) do
        :ok ->
          :ok

        {:error, reason} ->
          Logger.error("[Kafka] Failed to publish tx #{tx_hash}: #{inspect(reason)}")
      end
    end)
  end
end
