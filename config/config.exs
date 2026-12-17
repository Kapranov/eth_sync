import Config

config :eth_sync,
  start_sync: true,
  jsonl_path: "priv/data/blocks.jsonl",
  jsonl_rotation: :daily,
  jsonl_compress_closed: true

import_config "#{config_env()}.exs"
