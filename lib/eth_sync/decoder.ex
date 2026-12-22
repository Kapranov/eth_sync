defmodule EthSync.Decoder do
  @moduledoc false
  use GenStage
  require Logger

  alias EthSync.Block

  def start_link(opts \\ []) do
    GenStage.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(opts) do
    subscribe_to =
      Keyword.get(opts, :subscribe_to, [{EthSync.Producer, max_demand: 10, min_demand: 2}])

    {:producer_consumer, %{},
     dispatcher: GenStage.BroadcastDispatcher,
     subscribe_to: subscribe_to}
  end

  @impl true
  def handle_events(raw_events, _from, state) do
    decoded_blocks =
      Enum.flat_map(raw_events, fn
        {:ok, raw_block} ->
          [Block.from_rpc(raw_block)]

        {:error, reason} ->
          Logger.error("Skipping failed block fetch: #{inspect(reason)}")
          []
      end)

    {:noreply, decoded_blocks, state}
  end
end
