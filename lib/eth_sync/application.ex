defmodule EthSync.Application do
  @moduledoc false
  use Application

  @impl true
  @spec start(any(), any()) :: {:error, any()} | {:ok, pid()}
  def start(_type, _args) do
    children =
      if Application.get_env(:eth_sync, :start_sync, true) do
        [
          # 1. Polls Infura & resumes from last block in priv/data
          {EthSync.Producer, initial_block: :latest, jsonl_path: "priv/data/blocks.jsonl"},

          # 2. Decodes raw RPC blocks & broadcasts to all subscribed consumers
          {EthSync.Decoder, subscribe_to: [{EthSync.Producer, max_demand: 10, min_demand: 2}]},

          # 3a. Parallel Consumer 1: Writes rotated JSONL files to priv/data
          {EthSync.Consumer,
           persist_fn: &EthSync.Storage.Jsonl.write_block(&1, "priv/data/blocks.jsonl"),
           subscribe_to: [{EthSync.Decoder, max_demand: 5, min_demand: 1}]},

          # 3b. Parallel Consumer 2: Publishes to local Kafka (eth.blocks & eth.transactions)
          {EthSync.KafkaConsumer,
            subscribe_to: [{EthSync.Decoder, max_demand: 20, min_demand: 5}]}
        ]
      else
        []
      end

    opts = [strategy: :one_for_one, name: EthSync.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
