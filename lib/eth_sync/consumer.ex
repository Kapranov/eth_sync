defmodule EthSync.Consumer do
  @moduledoc false
  use GenStage
  require Logger

  alias EthSync.{Block, Storage.Jsonl}

  @name __MODULE__

  def start_link(opts \\ []) do
    start_opts =
      case Keyword.get(opts, :name, @name) do
        nil -> []
        name -> [name: name]
      end

    GenStage.start_link(@name, opts, start_opts)
  end

  @impl true
  def init(opts) do
    persist_fn = Keyword.get(opts, :persist_fn, &Jsonl.write_block/1)

    subscribe_to =
      Keyword.get(opts, :subscribe_to, [{EthSync.Decoder, max_demand: 5, min_demand: 1}])

    {:consumer, %{persist_fn: persist_fn}, subscribe_to: subscribe_to}
  end

  @impl true
  def handle_events(blocks, _from, state) do
    Enum.each(blocks, fn %Block{} = block ->
      case state.persist_fn.(block) do
        :ok ->
          Logger.info(
            "[JSONL] Persisted block ##{block.number} (#{length(block.transactions)} txs, timestamp: #{block.timestamp})"
          )

        {:error, reason} ->
          Logger.error("[JSONL] Failed to persist block ##{block.number}: #{inspect(reason)}")
      end
    end)

    {:noreply, [], state}
  end
end
