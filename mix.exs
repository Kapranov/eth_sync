defmodule EthSync.MixProject do
  use Mix.Project

  def project do
    [
      app: :eth_sync,
      version: "0.2.0",
      elixir: "~> 1.20.5",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {EthSync.Application, []}
    ]
  end

  defp deps do
    [
      {:gen_stage, "~> 1.3.2"},
      {:hackney, "~> 4.14.1"},
      {:jason, "~> 1.4.1"},
      {:tesla, "~> 1.23.0"}
    ]
  end
end
