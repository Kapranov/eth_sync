# EthSync

[![CI](https://github.com)](https://github.com)
[![GitHub Release](https://shields.io)](https://github.com)
[![Elixir](https://shields.io)](https://elixir-lang.org)
[![OTP](https://shields.io)](https://erlang.org)
[![License](https://shields.io)](https://github.com)

#### Updated version 20 Dec 2026 by Oleg G.Kapranov

An Ethereum block and transaction indexer built in Elixir using **GenStage** and **Tesla**. `EthSync` streams blocks from an Ethereum JSON-RPC endpoint (such as Infura), decodes hex-encoded block and transaction payloads into structured Elixir types, and persists them to daily-rotated, auto-compressed JSON Lines (`.jsonl` / `.jsonl.gz`) shards with automatic checkpoint resumption.

## Architecture

```text
+-------------------+       demand        +-------------------+

| EthSync.Consumer  | ------------------> | EthSync.Producer  |
|   (GenStage)      | <------------------ |   (GenStage)      |
+-------------------+   {:ok, raw_block}  +-------------------+

         |                                          |
         v                                          v
+-------------------+                     +-------------------+

|   EthSync.Block   |                     |  EthSync.Infura   |
| (Hex RPC Decoder) |                     |  (Tesla JSON-RPC) |
+-------------------+                     +-------------------+
         |
         v
+-----------------------+

| EthSync.Storage.Jsonl |
| (Daily Rotation + GZ) |
+-----------------------+
```

### Key Components
* **`EthSync.Infura`**: Runtime-configured `Tesla.client/1` wrapper for Ethereum JSON-RPC calls (`eth_blockNumber`, `eth_getBlockByNumber`), handling HTTP `429`/`5xx`, JSON-RPC errors, and transport failures.
* **`EthSync.Producer`**: Demand-driven `GenStage` producer that:
  * Resumes automatically from `last_saved_block + 1` on startup (falling back to `:latest` on a fresh run).
  * Polls the chain head (`Process.send_after/3`) when `:block_not_found` is reached without skipping block numbers.
  * Retries transient rate limits (`429`) and network timeouts with capped exponential backoff.
* **`EthSync.Consumer`**: `GenStage` consumer with bounded demand (`max_demand: 5, min_demand: 1`) that decodes raw RPC blocks via `EthSync.Block` and writes them via `EthSync.Storage.Jsonl`.
* **`EthSync.Block`**: Decodes `0x`-prefixed hex fields (`number`, `timestamp`, `gasUsed`, `value`, `gasPrice`, `nonce`) into native Elixir integers, `%DateTime{}` structs, and transaction maps.
* **`EthSync.Storage.Jsonl`**: Appends JSON-encoded blocks to daily-rotated files (`blocks_YYYY-MM-DD.jsonl`), asynchronously compresses closed days to `.jsonl.gz` via `:zlib`, and reads the last block in O(1) from EOF on restart.

---

## Requirements

* **Erlang/OTP 29.2** & **Elixir 1.20.5** (pinned in `.tool-versions`)
* **Infura API Key** (or any compatible Ethereum JSON-RPC endpoint)
* CLI tools for `Makefile` stats/queries: `jq`, `zcat`, `zgrep`

---

## Quick Start (Development)

0. **Helps:**
   ```bash
   make help
   ```

1. **Install runtime tools and dependencies:**
   ```bash
   make setup
   ```

2. **Configure your Infura API key:**
   ```bash
   export INFURA_API_KEY="your_infura_project_id"
   # Optional: override network (defaults to https://infura.io)
   export INFURA_BASE_URL="https://infura.io"
   ```

3. **Run the test suite and checks:**
   ```bash
   make check
   ```

4. **Start an interactive session:**
   ```bash
   make run
   ```

5. **Metadata summary:**

   ```bash
   zcat priv/data/blocks_2026-12-16.jsonl.gz | jq '.number'
   make query BLOCK=26649232
   make query BLOCK=26649232 SUMMARY=1

   zcat priv/data/blocks_2026-12-16.jsonl.gz | jq -r '.transactions[].hash'
   make query-tx DATA_DIR=priv/data TX=0x347adf93ee9e106809f86b47cec631ba68fba13d195d4c8f98c6d1fff161222a
   ```
6. **Monitor synced data:**

   ```bash
   wc -l priv/data/blocks_2026-12-16.jsonl.gz
   zcat priv/data/blocks_2026-12-16.jsonl.gz | tail -n 1 | jq '{number, hash, timestamp, tx_count: (.transactions | length)}'
   ```

7. **Run shell with your `JSONL_PATH` environment variable set:**

   ```bash
   JSONL_PATH="priv/data/blocks.jsonl" iex -S mix

   JSONL_PATH="priv/data/blocks.jsonl" mix run --no-halt

   # Should return: "priv/data/blocks.jsonl"
   EthSync.Storage.Jsonl.default_path()

   # Should return: "priv/data/blocks_2026-12-18.jsonl"
   EthSync.Storage.Jsonl.rotated_path(%{}, EthSync.Storage.Jsonl.default_path(), :daily)
   ```

---

## Configuration

Runtime configuration is managed via environment variables in `config/runtime.exs`:

| Variable | Required | Default | Description |
| :--- | :--- | :--- | :--- |
| `INFURA_API_KEY` | Yes (except `:test`) | — | Infura Project ID / API key |
| `INFURA_BASE_URL` | No | `https://infura.io` | Ethereum JSON-RPC base URL |
| `JSONL_PATH` | No | `~/.local/share/eth_sync/blocks.jsonl` | Base output path for JSONL shards |

Compile-time defaults in `config/config.exs`:
* `start_sync`: `true` (`false` in `config/test.exs`)
* `jsonl_rotation`: `:daily` (`:daily`, `{:blocks, 10_000}`, or `:none`)

---

## Makefile Commands

Run `make` or `make help` to view all targets:

| Command | Description |
| :--- | :--- |
| `make tools` | Install Erlang & Elixir versions from `.tool-versions` via `asdf` |
| `make setup` | Bootstrap runtime tools (`make tools`) and Mix dependencies (`make deps`) |
| `make compile` | Compile with `--warnings-as-errors` |
| `make format` | Format Elixir source and config files |
| `make test` | Run the ExUnit test suite |
| `make check` | Run formatter check, strict compile, and tests |
| `make run` | Source `~/.config/eth_sync/env` (if present) and start `iex -S mix` |
| `make release` | Build a production `MIX_ENV=prod` Elixir release |
| `make deploy` | Run tests, rebuild release, and restart the systemd service |
| `make start` / `stop` / `restart` | Control the `eth_sync.service` systemd user unit |
| `make status` | Show systemd service status and JSONL shard file sizes |
| `make logs` | Tail live logs from `journalctl --user -u eth_sync.service` |
| `make stats` | Summarize total blocks, transactions, block/date range, and disk usage |
| `make query BLOCK=<num> [SUMMARY=1]` | Inspect a specific block across all `.jsonl` / `.jsonl.gz` shards |
| `make query-tx TX=<hash>` | Look up a single transaction hash across all shards |

---

## Production Deployment (Elixir Release + systemd)

1. **Create the environment file (`~/.config/eth_sync/env`):**
   ```bash
   mkdir -p ~/.config/eth_sync ~/.local/share/eth_sync
   cat <<'EOF' > ~/.config/eth_sync/env
   INFURA_API_KEY=your_actual_infura_key
   INFURA_BASE_URL=https://infura.io
   JSONL_PATH=/home/kapranov/.local/share/eth_sync/blocks.jsonl
   EOF
   chmod 600 ~/.config/eth_sync/env
   ```

2. **Build the release:**
   ```bash
   make release
   ```

3. **Install and enable the systemd user service (`~/.config/systemd/user/eth_sync.service`):**
   ```ini
   [Unit]
   Description=EthSync Ethereum Block Indexer
   After=network-online.target
   Wants=network-online.target

   [Service]
   Type=exec
   EnvironmentFile=%h/.config/eth_sync/env
   WorkingDirectory=%h/.local/share/eth_sync
   ExecStart=/home/kapranov/Projects/bin/elixir-projects/eth_sync/_build/prod/rel/eth_sync/bin/eth_sync start
   ExecStop=/home/kapranov/Projects/bin/elixir-projects/eth_sync/_build/prod/rel/eth_sync/bin/eth_sync stop
   Restart=on-failure
   RestartSec=5
   KillSignal=SIGTERM
   TimeoutStopSec=30

   [Install]
   WantedBy=default.target
   ```

4. **Enable lingering and start the service:**
   ```bash
   systemctl --user daemon-reload
   systemctl --user enable --now eth_sync.service
   sudo loginctl enable-linger \$USER
   ```

5. **Monitor and query synced data:**
   ```bash
   make status
   make stats
   make logs
   ```
6. **Kafka:**
   ```bash
   # 1. Generate a cluster UUID
   CLUSTER_ID=$(kafka-storage.sh random-uuid)

   # 2. Format the KRaft storage directory using the Arch server config
   sudo -u kafka kafka-storage.sh format --standalone -t "$CLUSTER_ID" -c /etc/kafka/server.properties

   # 3. Start and enable the systemd service
   sudo systemctl enable --now kafka.service

   # 4. Check systemd service status
   systemctl status kafka.service

   # 5. Confirm port 9092 is open
   ss -tlnp | grep 9092

   # 6. Create eth.blocks and eth.transactions with multiple
   # partitions so downstream consumers can scale horizontally:
   kafka-topics.sh --create \
     --bootstrap-server localhost:9092 \
     --topic eth.blocks \
     --partitions 3 \
     --replication-factor 1

   kafka-topics.sh --create \
     --bootstrap-server localhost:9092 \
     --topic eth.transactions \
     --partitions 6 \
     --replication-factor 1

   # 7. Verify :brod Is Loaded
   iex -S mix -e "IO.inspect(Application.ensure_all_started(:brod))"

   kafka-console-consumer.sh \
     --bootstrap-server localhost:9092 \
     --topic eth.blocks \
     --from-beginning

   kafka-console-consumer.sh \
     --bootstrap-server localhost:9092 \
     --topic eth.transactions \
     --from-beginning \
     --max-messages 5

   tail -n 2 priv/data/blocks_*.jsonl | jq .
   ```
7. **To wipe all existing messages:**
   ```bash
   # 1. Delete the eth.transactions topic
   kafka-topics.sh --delete \
     --bootstrap-server localhost:9092 \
     --topic eth.transactions

   # 2. Recreate it with your original partition count (6)
   kafka-topics.sh --create \
     --bootstrap-server localhost:9092 \
     --topic eth.transactions \
     --partitions 6 \
     --replication-factor 1

   # 3. Purge Messages Without Deleting the Topic
   # 3.1. Set retention to 100ms so Kafka marks all existing log segments for deletion
   kafka-configs.sh --bootstrap-server localhost:9092 \
     --entity-type topics \
     --entity-name eth.transactions \
     --alter --add-config retention.ms=100

   # 3.2. Wait ~5–10 seconds for Kafka's log cleaner background thread to purge the segments,
   #      then remove the temporary retention override
   kafka-configs.sh --bootstrap-server localhost:9092 \
     --entity-type topics \
     --entity-name eth.transactions \
     --alter --delete-config retention.ms

   # 4. Verify the Topic Is Empty
   kafka-console-consumer.sh \
     --bootstrap-server localhost:9092 \
     --topic eth.transactions \
     --from-beginning \
     --timeout-ms 2000
   ```


----

#### lugatex(at)yahoo(dot)com

[1]: https://www.ethereum.org/
[2]: https://infura.io/
[3]: https://github.com/teamon/tesla
[4]: https://github.com/Kapranov/eth_sync
