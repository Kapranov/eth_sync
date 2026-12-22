import Config

config :logger, level: :warning

config :tesla, adapter: Tesla.Mock

config :eth_sync,
  start_sync: false,
  jsonl_path: Path.join(System.tmp_dir!(), "eth_sync_test_blocks.jsonl"),
  jsonl_rotation: :none

config :brod, clients: []
