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
      {:brod, "~> 4.7.2"},
      # Optional: required if using TLS/SSL with verify_peer in production
      # {:castore, "~> 1.0"},
      {:gen_stage, "~> 1.3.2"},
      {:jason, "~> 1.4.1"},
      {:tesla, "~> 1.23.0"}
    ]
  end
end
