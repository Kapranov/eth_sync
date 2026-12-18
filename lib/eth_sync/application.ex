defmodule EthSync.Application do
  @moduledoc false

  use Application

  @impl true
  @spec start(any(), any()) :: {:error, any()} | {:ok, pid()}
  def start(_type, _args) do
    children =
      if Application.get_env(:eth_sync, :start_sync, true) do
        [
          EthSync.Producer,
          EthSync.Consumer
        ]
      else
        []
      end

    opts = [strategy: :one_for_one, name: EthSync.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
