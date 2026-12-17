defmodule EthSync.Storage.JsonlTest do
  @moduledoc false

  use ExUnit.Case, async: true

  alias EthSync.{
    Block,
    Storage.Jsonl
  }

  @tag :tmp_dir
  test "creates parent directories and appends one JSON line per block", %{tmp_dir: tmp_dir} do
    path = Path.join([tmp_dir, "nested", "blocks.jsonl"])

    block1 = %Block{
      number: 100,
      hash: "0xhash100",
      parent_hash: "0xhash99",
      timestamp: ~U[2026-12-16 12:00:00Z],
      gas_used: 21_000,
      gas_limit: 30_000_000,
      transactions: [%{hash: "0xtx1", value_wei: 500}]
    }

    block2 = %Block{
      number: 101,
      hash: "0xhash101",
      parent_hash: "0xhash100",
      timestamp: ~U[2026-12-16 12:00:12Z],
      gas_used: 42_000,
      gas_limit: 30_000_000,
      transactions: []
    }

    assert :ok = Jsonl.write_block(block1, path)
    assert :ok = Jsonl.write_block(block2, path)

    lines =
      path
      |> File.read!()
      |> String.split("\n", trim: true)

    assert length(lines) == 2

    decoded1 = Jason.decode!(Enum.at(lines, 0))
    decoded2 = Jason.decode!(Enum.at(lines, 1))

    assert decoded1["number"] == 100
    assert decoded1["timestamp"] == "2026-12-16T12:00:00Z"
    assert decoded1["transactions"] == [%{"hash" => "0xtx1", "value_wei" => 500}]

    assert decoded2["number"] == 101
    assert decoded2["transactions"] == []
  end

  @tag :tmp_dir
  test "last_block_number/1 returns :empty for missing/empty files and {:ok, last} otherwise", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "resume_blocks.jsonl")

    assert :empty = Jsonl.last_block_number(path)

    File.write!(path, "")
    assert :empty = Jsonl.last_block_number(path)

    block1 = %Block{
      number: 500,
      hash: "0x500",
      parent_hash: "0x499",
      timestamp: ~U[2026-12-16 12:00:00Z],
      gas_used: 21_000,
      gas_limit: 30_000_000,
      transactions: []
    }

    block2 = %{block1 | number: 501, hash: "0x501", parent_hash: "0x500"}

    assert :ok = Jsonl.write_block(block1, path)
    assert :ok = Jsonl.write_block(block2, path)
    assert {:ok, 501} = Jsonl.last_block_number(path)
  end

  @tag :tmp_dir
  test "rotates files daily by block UTC timestamp and resumes from latest file", %{
    tmp_dir: tmp_dir
  } do
    base_path = Path.join(tmp_dir, "blocks.jsonl")

    day1_block = %Block{
      number: 100,
      hash: "0x100",
      parent_hash: "0x99",
      timestamp: ~U[2026-12-15 23:59:55Z],
      gas_used: 21_000,
      gas_limit: 30_000_000,
      transactions: []
    }

    day2_block = %{day1_block | number: 101, hash: "0x101", timestamp: ~U[2026-12-16 00:00:07Z]}

    assert :ok = Jsonl.write_block(day1_block, base_path, :daily)
    assert :ok = Jsonl.write_block(day2_block, base_path, :daily)

    assert File.exists?(Path.join(tmp_dir, "blocks_2026-12-15.jsonl"))
    assert File.exists?(Path.join(tmp_dir, "blocks_2026-12-16.jsonl"))
    assert {:ok, 101} = Jsonl.last_block_number(base_path, :daily)
  end

  @tag :tmp_dir
  test "rotates files by block-count range and resumes across shards", %{tmp_dir: tmp_dir} do
    base_path = Path.join(tmp_dir, "blocks.jsonl")

    b1 = %Block{
      number: 999,
      hash: "0x999",
      parent_hash: "0x998",
      timestamp: ~U[2026-12-16 12:00:00Z],
      gas_used: 21_000,
      gas_limit: 30_000_000,
      transactions: []
    }

    b2 = %{b1 | number: 1_000, hash: "0x1000", parent_hash: "0x999"}

    assert :ok = Jsonl.write_block(b1, base_path, {:blocks, 1_000})
    assert :ok = Jsonl.write_block(b2, base_path, {:blocks, 1_000})

    assert File.exists?(Path.join(tmp_dir, "blocks_000000000_000000999.jsonl"))
    assert File.exists?(Path.join(tmp_dir, "blocks_000001000_000001999.jsonl"))
    assert {:ok, 1_000} = Jsonl.last_block_number(base_path, {:blocks, 1_000})
  end

  @tag :tmp_dir
  test "compresses closed daily shards to .jsonl.gz and resumes from compressed files", %{
    tmp_dir: tmp_dir
  } do
    base_path = Path.join(tmp_dir, "blocks.jsonl")

    day1_block = %Block{
      number: 200,
      hash: "0x200",
      parent_hash: "0x199",
      timestamp: ~U[2026-12-15 23:59:59Z],
      gas_used: 21_000,
      gas_limit: 30_000_000,
      transactions: []
    }

    day2_block = %{day1_block | number: 201, hash: "0x201", timestamp: ~U[2026-12-16 00:00:05Z]}

    assert :ok = Jsonl.write_block(day1_block, base_path, :daily, compress_async: false)
    assert :ok = Jsonl.write_block(day2_block, base_path, :daily, compress_async: false)

    day1_plain = Path.join(tmp_dir, "blocks_2026-12-15.jsonl")
    day1_gz = Path.join(tmp_dir, "blocks_2026-12-15.jsonl.gz")
    day2_plain = Path.join(tmp_dir, "blocks_2026-12-16.jsonl")

    refute File.exists?(day1_plain)
    assert File.exists?(day1_gz)
    assert File.exists?(day2_plain)

    # Verify gzipped content is valid JSONL
    decompressed = day1_gz |> File.read!() |> :zlib.gunzip() |> Jason.decode!()
    assert decompressed["number"] == 200

    # Even if day2's plain file were removed, resume still reads day1's .jsonl.gz
    File.rm!(day2_plain)
    assert {:ok, 200} = Jsonl.last_block_number(base_path, :daily)
  end
end
