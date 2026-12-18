defmodule EthSync.Consumer do
  @moduledoc false

  use GenStage
  require Logger

  alias EthSync.{
    Block,
    Producer,
    Storage.Jsonl
  }

  @name __MODULE__

  @spec start_link(keyword()) :: :ignore | {:error, any()} | {:ok, pid()}
  def start_link(opts \\ []) do
    start_opts =
      case Keyword.get(opts, :name, __MODULE__) do
        nil -> []
        name -> [name: name]
      end

    GenStage.start_link(@name, opts, start_opts)
  end

  @impl true
  @spec init(keyword()) :: {:consumer, %{persist_fn: any()}, [{:subscribe_to, any()}, ...]}
  def init(opts) do
    persist_fn = Keyword.get(opts, :persist_fn, &Jsonl.write_block/1)
    subscribe_to = Keyword.get(opts, :subscribe_to, [{Producer, max_demand: 5, min_demand: 1}])
    {:consumer, %{persist_fn: persist_fn}, subscribe_to: subscribe_to}
  end

  @impl true
  @spec handle_events(any(), any(), any()) :: {:noreply, [], any()}
  def handle_events(blocks, _from, state) do
    Enum.each(blocks, &process_block(&1, state.persist_fn))
    {:noreply, [], state}
  end

  defp process_block({:ok, raw_block}, persist_fn) do
    block = Block.from_rpc(raw_block)

    case persist_fn.(block) do
      :ok ->
        Logger.info(
          "Persisted block ##{block.number} (#{length(block.transactions)} txs, timestamp: #{block.timestamp})"
        )

      {:error, reason} ->
        Logger.error("Failed to persist block ##{block.number}: #{inspect(reason)}")
    end
  end

  defp process_block({:error, reason}, _persist_fn) do
    Logger.error("Failed to fetch block: #{inspect(reason)}")
  end
end
