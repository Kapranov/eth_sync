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

default_jsonl_path =
  Path.join([System.user_home!(), ".local", "share", "eth_sync", "blocks.jsonl"])

config :eth_sync, EthSync.Infura,
  base_url: infura_base_url,
  api_key: infura_api_key

if config_env() != :test do
  config :eth_sync,
    jsonl_path: System.get_env("JSONL_PATH", default_jsonl_path)
end
