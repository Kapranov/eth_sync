import Config

infura_base_url =
  System.get_env("INFURA_BASE_URL", "https://infura.io")

infura_api_key =
  System.get_env("INFURA_API_KEY") ||
    if config_env() != :test do
      raise """
      environment variable INFURA_API_KEY is missing.
      For example: export INFURA_API_KEY="your_infura_project_id"
      """
    end

default_jsonl_path = "priv/data/blocks.jsonl"

config :eth_sync, EthSync.Infura,
  base_url: infura_base_url,
  api_key: infura_api_key

# Parse comma-separated brokers (e.g., "localhost:9092,broker2:9092")
kafka_endpoints =
  System.get_env("KAFKA_BROKERS", "localhost:9092")
  |> String.split(",", trim: true)
  |> Enum.map(fn host_port ->
    [host, port] = String.split(host_port, ":")
    {host, String.to_integer(port)}
  end)

config :brod,
  clients: [
    eth_sync_kafka: [
      endpoints: kafka_endpoints,
      auto_start_producers: true,
      reconnect_cool_down_seconds: 5,
      default_producer_config: [
        required_acks: -1,
        compression: :gzip,
        partition_buffer_limit: 1024
      ]
    ]
  ]

if config_env() != :test do
  config :eth_sync,
    jsonl_path: System.get_env("JSONL_PATH", default_jsonl_path)
end
