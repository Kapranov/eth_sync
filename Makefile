APP_NAME := eth_sync
SERVICE_NAME := $(APP_NAME).service
ENV_FILE := $(HOME)/.config/$(APP_NAME)/env
DATA_DIR := $(HOME)/.local/share/$(APP_NAME)
DATA_DIR := priv/data
DATA_DIRS := $(DATA_DIR)

.DEFAULT_GOAL := help

.PHONY: help tools setup deps compile format check clean distclean test run release deploy start stop restart status logs stats latest query query-tx

help: ## Show available commands
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-14s\033[0m %s\n", $$1, $$2}'

tools: ## Install Erlang & Elixir versions from .tool-versions via asdf
	@asdf plugin list | grep -qx erlang || asdf plugin add erlang
	@asdf plugin list | grep -qx elixir || asdf plugin add elixir
	asdf install
	asdf reshim

setup: tools deps ## Bootstrap runtime tools and project dependencies

deps: ## Fetch and compile dependencies
	mix deps.get
	mix deps.compile

compile: ## Compile the project with warnings treated as errors
	mix compile --warnings-as-errors

format: ## Format Elixir source and config files
	mix format

check: ## Run formatter check, strict compile, and test suite
	mix format --check-formatted
	mix compile --warnings-as-errors
	mix test

clean: ## Remove compiled build artifacts and temporary files
	rm -rf ./deps ./tmp

distclean: clean ## Wipe build artifacts, dependencies, temp files, and mix.lock
	mix deps.clean --all
	rm -rf _build/ mix.lock

test: ## Run the ExUnit test suite
	mix test

run: ## Start interactive IEx session (loads ~/.config/eth_sync/env if present)
	@if [ -f "$(ENV_FILE)" ]; then set -a && . "$(ENV_FILE)" && set +a; fi; \
	iex -S mix

release: ## Build production Elixir release
	MIX_ENV=prod mix deps.get --only prod
	MIX_ENV=prod mix release --overwrite

deploy: test release restart ## Run tests, rebuild release, and restart systemd service

start: ## Start the systemd user service
	systemctl --user start $(SERVICE_NAME)

stop: ## Stop the systemd user service
	systemctl --user stop $(SERVICE_NAME)

restart: ## Restart the systemd user service
	systemctl --user restart $(SERVICE_NAME)

status: ## Check systemd service status and latest synced block
	systemctl --user status $(SERVICE_NAME) --no-pager
	@echo "\n--- JSONL shards ---"
	@find $(DATA_DIRS) -maxdepth 1 -name 'blocks*.jsonl*' -exec ls -lh {} + 2>/dev/null || echo "No block files yet"

logs: ## Follow live systemd journal logs
	journalctl --user -u $(SERVICE_NAME) -f

stats: ## Summarize synced blocks, transactions, date range, and disk usage
	@files=$$(find $(DATA_DIRS) -maxdepth 1 -name 'blocks*.jsonl*' 2>/dev/null | awk -F/ '{print $$NF "\t" $$0}' | sort | cut -f2-); \
	if [ -z "$$files" ]; then \
		echo "No JSONL block files found in $(DATA_DIRS)"; \
		exit 0; \
	fi; \
	shard_count=$$(printf "%s\n" "$$files" | wc -l); \
	total_disk=$$(du -ch $$files | tail -n 1 | awk '{print $$1}'); \
	latest_file=$$(printf "%s\n" "$$files" | tail -n 1); \
	echo "Directories:    $(DATA_DIRS)"; \
	echo "Shard count:    $$shard_count"; \
	echo "Total disk:     $$total_disk"; \
	echo "Latest shard:   $$(basename "$$latest_file")"; \
	zcat -f $$files | jq -rn 'reduce inputs as $$b ({blocks: 0, txs: 0, first_num: null, last_num: null, first_ts: null, last_ts: null}; .blocks += 1 | .txs += ($$b.transactions | length) | .first_num = (.first_num // $$b.number) | .last_num = $$b.number | .first_ts = (.first_ts // $$b.timestamp) | .last_ts = $$b.timestamp) | "Total blocks:   \(.blocks)", "Total txs:      \(.txs)", "Block range:    #\(.first_num) -> #\(.last_num)", "Date range:     \(.first_ts) -> \(.last_ts)"'

latest: ## Show a summary of the most recently persisted block
	@latest_file=$$(find $(DATA_DIRS) -maxdepth 1 -name 'blocks*.jsonl*' 2>/dev/null | awk -F/ '{print $$NF "\t" $$0}' | sort | cut -f2- | tail -n 1); \
	if [ -z "$$latest_file" ]; then \
		echo "No JSONL block files found in $(DATA_DIRS)"; \
		exit 1; \
	fi; \
	zcat -f "$$latest_file" | tail -n 1 | jq '{number, hash, timestamp, tx_count: (.transactions | length)}'

query: ## Inspect a specific block from JSONL shards (usage: make query BLOCK=26643695 [SUMMARY=1])
	@if [ -z "$(BLOCK)" ]; then \
		echo "Usage: make query BLOCK=<number> [SUMMARY=1]"; \
		exit 1; \
	fi; \
	files=$$(find $(DATA_DIRS) -maxdepth 1 -name 'blocks*.jsonl*' 2>/dev/null | awk -F/ '{print $$NF "\t" $$0}' | sort | cut -f2-); \
	if [ -z "$$files" ]; then \
		echo "No JSONL block files found in $(DATA_DIRS)"; \
		exit 1; \
	fi; \
	if [ "$(SUMMARY)" = "1" ]; then \
		result=$$(zcat -f $$files | jq -c --argjson num "$(BLOCK)" 'select(.number == $$num) | {number, hash, parent_hash, timestamp, gas_used, gas_limit, tx_count: (.transactions | length)}' | head -n 1); \
	else \
		result=$$(zcat -f $$files | jq -c --argjson num "$(BLOCK)" 'select(.number == $$num)' | head -n 1); \
	fi; \
	if [ -z "$$result" ]; then \
		echo "Block #$(BLOCK) not found in $(DATA_DIRS)"; \
		exit 1; \
	fi; \
	echo "$$result" | jq .

query-tx: ## Look up a transaction hash across all JSONL shards (usage: make query-tx TX=0x...)
	@if [ -z "$(TX)" ]; then \
		echo "Usage: make query-tx TX=<0x_transaction_hash>"; \
		exit 1; \
	fi; \
	files=$$(find $(DATA_DIRS) -maxdepth 1 -name 'blocks*.jsonl*' 2>/dev/null | awk -F/ '{print $$NF "\t" $$0}' | sort | cut -f2-); \
	if [ -z "$$files" ]; then \
		echo "No JSONL block files found in $(DATA_DIRS)"; \
		exit 1; \
	fi; \
	result=$$(zgrep -ihF "$(TX)" $$files 2>/dev/null | jq -c --arg tx "$$(echo "$(TX)" | tr '[:upper:]' '[:lower:]')" '. as $$b | .transactions[] | select((.hash | ascii_downcase) == $$tx) | {block_number: $$b.number, block_hash: $$b.hash, timestamp: $$b.timestamp, transaction: .}' | head -n 1); \
	if [ -z "$$result" ]; then \
		echo "Transaction $(TX) not found in $(DATA_DIRS)"; \
		exit 1; \
	fi; \
	echo "$$result" | jq .
