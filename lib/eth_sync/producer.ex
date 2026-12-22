defmodule EthSync.Producer do
  @moduledoc false

  use GenStage
  require Logger

  alias EthSync.{
    Infura,
    Storage.Jsonl
  }

  @default_base_backoff_ms 500
  @default_max_backoff_ms 30_000
  @default_poll_interval_ms 3_000
  @default_jsonl_path "priv/data/blocks.jsonl"
  @name __MODULE__

  @spec start_link(any()) :: :ignore | {:error, any()} | {:ok, pid()}
  def start_link([]), do: start_link(:latest)

  def start_link(opts) when is_list(opts) do
    start_opts =
      case Keyword.get(opts, :name, @name) do
        nil -> []
        name -> [name: name]
      end

    GenStage.start_link(@name, opts, start_opts)
  end

  def start_link(initial_block) do
    GenStage.start_link(@name, [initial_block: initial_block], name: @name)
  end

  @impl true
  @spec init(:latest | :resume | keyword() | integer()) ::
          {:producer,
           %{
             base_backoff_ms: any(),
             demand: 0,
             jsonl_path: any(),
             max_backoff_ms: any(),
             next_block: number(),
             poll_interval_ms: any(),
             retry_attempt: 0,
             timer: nil
           }}
          | {:stop, any()}
  def init(opts) when is_list(opts) do
    initial_block = Keyword.get(opts, :initial_block, :resume)
    poll_interval_ms = Keyword.get(opts, :poll_interval_ms, @default_poll_interval_ms)
    base_backoff_ms = Keyword.get(opts, :base_backoff_ms, @default_base_backoff_ms)
    max_backoff_ms = Keyword.get(opts, :max_backoff_ms, @default_max_backoff_ms)
    jsonl_path = Keyword.get(opts, :jsonl_path, @default_jsonl_path)

    do_init(initial_block, %{
      poll_interval_ms: poll_interval_ms,
      base_backoff_ms: base_backoff_ms,
      max_backoff_ms: max_backoff_ms,
      jsonl_path: jsonl_path
    })
  end

  def init(initial_block) do
    do_init(initial_block, %{
      poll_interval_ms: @default_poll_interval_ms,
      base_backoff_ms: @default_base_backoff_ms,
      max_backoff_ms: @default_max_backoff_ms,
      jsonl_path: @default_jsonl_path
    })
  end

  defp do_init(:resume, config) do
    case Jsonl.last_block_number(config.jsonl_path) do
      {:ok, last_block} ->
        next_block = last_block + 1
        Logger.info("Resuming sync from block #{next_block} (last saved: #{last_block})")
        {:producer, build_state(next_block, config)}

      :empty ->
        Logger.info("No saved blocks found; falling back to latest chain head")
        do_init(:latest, config)
    end
  end

  defp do_init(:latest, config) do
    case Infura.latest_block_number() do
      {:ok, block_number} ->
        Logger.info("Starting sync from latest block #{block_number}")
        {:producer, build_state(block_number, config)}

      {:error, reason} ->
        Logger.error("Failed to fetch initial block number: #{inspect(reason)}")
        {:stop, reason}
    end
  end

  defp do_init(initial_block, config) when is_integer(initial_block) do
    Logger.info("Starting sync from block #{initial_block}")
    {:producer, build_state(initial_block, config)}
  end

  defp build_state(next_block, config) do
    Map.merge(config, %{
      next_block: next_block,
      demand: 0,
      timer: nil,
      retry_attempt: 0
    })
  end

  @impl true
  @spec handle_demand(number(), %{:demand => number(), optional(any()) => any()}) ::
          {:noreply, list(), %{:demand => any(), optional(any()) => any()}}
  def handle_demand(incoming_demand, state) when incoming_demand > 0 do
    Logger.debug("Demanding #{incoming_demand}")
    dispatch_blocks(%{state | demand: state.demand + incoming_demand})
  end

  @impl true
  @spec handle_info(:poll_head, %{:timer => any(), optional(any()) => any()}) ::
          {:noreply, list(), %{:demand => any(), optional(any()) => any()}}
  def handle_info(:poll_head, state) do
    dispatch_blocks(%{state | timer: nil})
  end

  defp dispatch_blocks(%{demand: 0} = state), do: {:noreply, [], state}

  defp dispatch_blocks(state) do
    {blocks, next_block, remaining_demand, wait_action, retry_attempt} =
      fetch_blocks(state.next_block, state.demand, state.retry_attempt, state, [])

    new_state =
      %{
        state
        | next_block: next_block,
          demand: remaining_demand,
          retry_attempt: retry_attempt
      }
      |> maybe_schedule_wait(wait_action)

    {:noreply, blocks, new_state}
  end

  defp fetch_blocks(next_block, 0, retry_attempt, _state, acc),
    do: {Enum.reverse(acc), next_block, 0, nil, retry_attempt}

  defp fetch_blocks(next_block, demand, retry_attempt, state, acc) do
    Logger.debug("Fetching block #{next_block}")

    case Infura.get_block(next_block) do
      {:ok, _block} = event ->
        fetch_blocks(next_block + 1, demand - 1, 0, state, [event | acc])

      {:error, :block_not_found} ->
        Logger.info(
          "Reached chain head at block #{next_block}; polling in #{state.poll_interval_ms}ms"
        )

        {Enum.reverse(acc), next_block, demand, {:poll, state.poll_interval_ms}, 0}

      {:error, reason} = event ->
        if transient_error?(reason) do
          next_attempt = retry_attempt + 1
          delay_ms = backoff_delay(next_attempt, state.base_backoff_ms, state.max_backoff_ms)

          Logger.warning(
            "Transient error fetching block #{next_block} (#{inspect(reason)}); retrying in #{delay_ms}ms (attempt #{next_attempt})"
          )

          {Enum.reverse(acc), next_block, demand, {:backoff, delay_ms}, next_attempt}
        else
          fetch_blocks(next_block + 1, demand - 1, 0, state, [event | acc])
        end
    end
  end

  defp transient_error?({:http_error, 429, _body}), do: true
  defp transient_error?({:http_error, status, _body}) when status in 500..599, do: true
  defp transient_error?({:rpc_error, %{"code" => code}}) when code in [-32005, -32603], do: true

  defp transient_error?(reason) when reason in [:timeout, :econnrefused, :closed, :nxdomain],
    do: true

  defp transient_error?(_), do: false

  defp backoff_delay(attempt, base_ms, max_ms) do
    delay = trunc(base_ms * :math.pow(2, attempt - 1))
    min(delay, max_ms)
  end

  defp maybe_schedule_wait(%{timer: nil, demand: demand} = state, {_type, delay_ms})
       when demand > 0 do
    timer = Process.send_after(self(), :poll_head, delay_ms)
    %{state | timer: timer}
  end

  defp maybe_schedule_wait(state, _wait_action), do: state
end
