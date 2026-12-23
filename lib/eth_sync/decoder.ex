defmodule EthSync.Decoder do
  @moduledoc false
  use GenStage
  require Logger

  alias EthSync.Block

  @name __MODULE__

  @spec start_link(keyword()) :: :ignore | {:error, any()} | {:ok, pid()}
  def start_link(opts \\ []) do
    start_opts =
      case Keyword.get(opts, :name, @name) do
        nil -> []
        name -> [name: name]
      end

    GenStage.start_link(@name, opts, start_opts)
  end

  @impl true
  @spec init(keyword()) ::
          {:producer_consumer, %{},
           [{:dispatcher, GenStage.BroadcastDispatcher} | {:subscribe_to, any()}, ...]}
  def init(opts) do
    subscribe_to =
      Keyword.get(opts, :subscribe_to, [{EthSync.Producer, max_demand: 10, min_demand: 2}])

    {:producer_consumer, %{},
     dispatcher: GenStage.BroadcastDispatcher,
     subscribe_to: subscribe_to}
  end

  @impl true
  @spec handle_events(any(), any(), any()) :: {:noreply, list(), any()}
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
