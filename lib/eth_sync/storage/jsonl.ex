defmodule EthSync.Storage.Jsonl do
  @moduledoc false

  require Logger

  @default_path "priv/data/blocks.jsonl"
  @chunk_size 4_096

  @spec write_block(any(), any(), :daily | :none | {:blocks, pos_integer()}, any()) ::
          :ok
          | {:error,
             atom()
             | %{
                 :__exception__ => any(),
                 :__struct__ => Jason.EncodeError | Protocol.UndefinedError,
                 optional(atom()) => any()
               }}
  def write_block(block, path \\ default_path(), rotation \\ default_rotation(), opts \\ []) do
    target_path = rotated_path(block, path, rotation)

    with :ok <- File.mkdir_p(Path.dirname(target_path)),
         {:ok, encoded} <- Jason.encode(block),
         :ok <- File.write(target_path, [encoded, "\n"], [:append, :utf8]) do
      maybe_compress_closed_files(target_path, path, rotation, opts)
      :ok
    end
  end

  @spec last_block_number(any(), any()) :: any()
  @doc """
  Returns {:ok, number} for the last saved block across rotated (.jsonl or .jsonl.gz)
  or single JSONL files, or :empty if no valid records exist.
  """
  def last_block_number(path \\ default_path(), rotation \\ default_rotation()) do
    path
    |> candidate_files(rotation)
    |> Enum.find_value(:empty, fn file ->
      case read_last_block_from_file(file) do
        {:ok, number} -> {:ok, number}
        :empty -> nil
      end
    end)
  end

  @spec default_path() :: any()
  def default_path do
    Application.get_env(:eth_sync, :jsonl_path, @default_path)
  end

  @spec default_rotation() :: any()
  def default_rotation do
    Application.get_env(:eth_sync, :jsonl_rotation, :daily)
  end

  @spec rotated_path(any(), any(), :daily | :none | {:blocks, pos_integer()}) :: any()
  @doc false
  def rotated_path(_block, base_path, :none), do: base_path

  def rotated_path(%{timestamp: %DateTime{} = dt}, base_path, :daily) do
    date_str = Date.to_iso8601(DateTime.to_date(dt))
    insert_suffix(base_path, date_str)
  end

  def rotated_path(_block, base_path, :daily) do
    date_str = Date.to_iso8601(Date.utc_today())
    insert_suffix(base_path, date_str)
  end

  def rotated_path(%{number: number}, base_path, {:blocks, chunk_size})
      when is_integer(number) and is_integer(chunk_size) and chunk_size > 0 do
    start_num = div(number, chunk_size) * chunk_size
    end_num = start_num + chunk_size - 1
    suffix = "#{pad_block(start_num)}_#{pad_block(end_num)}"
    insert_suffix(base_path, suffix)
  end

  @spec compress_file(binary()) :: :ok | {:error, atom()} | {:ok, <<_::24, _::_*8>>}
  @doc """
  Compresses `source_path` into `source_path <> ".gz"` using streaming :zlib
  and removes the original file only after compression succeeds.
  """
  def compress_file(source_path) do
    gz_path = source_path <> ".gz"
    tmp_gz_path = gz_path <> ".tmp"

    with {:ok, raw_data} <- File.read(source_path),
         compressed <- :zlib.gzip(raw_data),
         :ok <- File.write(tmp_gz_path, compressed),
         :ok <- File.rename(tmp_gz_path, gz_path),
         :ok <- File.rm(source_path) do
      Logger.info(
        "Compressed closed shard #{Path.basename(source_path)} -> #{Path.basename(gz_path)}"
      )

      {:ok, gz_path}
    else
      {:error, :enoent} ->
        :ok

      {:error, reason} = error ->
        File.rm(tmp_gz_path)
        Logger.warning("Failed to compress #{source_path}: #{inspect(reason)}")
        error
    end
  end

  defp maybe_compress_closed_files(_target_path, _base_path, :none, _opts), do: :ok

  defp maybe_compress_closed_files(target_path, base_path, _rotation, opts) do
    if Application.get_env(:eth_sync, :jsonl_compress_closed, true) do
      dir = Path.dirname(base_path)
      ext = Path.extname(base_path)
      stem = Path.basename(base_path, ext)

      closed_files =
        Path.join(dir, "#{stem}_*#{ext}")
        |> Path.wildcard()
        |> Enum.filter(&(&1 < target_path))

      async? = Keyword.get(opts, :compress_async, true)

      Enum.each(closed_files, fn file ->
        if async? do
          Task.start(fn -> compress_file(file) end)
        else
          compress_file(file)
        end
      end)
    end

    :ok
  end

  defp insert_suffix(base_path, suffix) do
    dir = Path.dirname(base_path)
    ext = Path.extname(base_path)
    stem = Path.basename(base_path, ext)
    Path.join(dir, "#{stem}_#{suffix}#{ext}")
  end

  defp pad_block(num), do: num |> Integer.to_string() |> String.pad_leading(9, "0")

  defp candidate_files(base_path, :none), do: [base_path]

  defp candidate_files(base_path, _rotation) do
    dir = Path.dirname(base_path)
    ext = Path.extname(base_path)
    stem = Path.basename(base_path, ext)

    uncompressed = Path.wildcard(Path.join(dir, "#{stem}_*#{ext}"))
    compressed = Path.wildcard(Path.join(dir, "#{stem}_*#{ext}.gz"))

    rotated =
      (uncompressed ++ compressed)
      |> Enum.sort_by(&sort_key(&1, ext), :desc)

    rotated ++ [base_path]
  end

  # Normalize "blocks_2026-12-16.jsonl" and "blocks_2026-12-16.jsonl.gz" so dates sort accurately
  defp sort_key(path, ext) do
    path
    |> Path.basename()
    |> String.replace_suffix(".gz", "")
    |> String.replace_suffix(ext, "")
  end

  defp read_last_block_from_file(path) do
    if String.ends_with?(path, ".gz") do
      read_last_block_from_gzip(path)
    else
      read_last_block_from_plain(path)
    end
  end

  defp read_last_block_from_gzip(path) do
    with {:ok, gz_data} <- File.read(path),
         raw_data <- :zlib.gunzip(gz_data),
         line when is_binary(line) <- raw_data |> String.split("\n", trim: true) |> List.last(),
         {:ok, %{"number" => number}} when is_integer(number) <- Jason.decode(line) do
      {:ok, number}
    else
      _ -> :empty
    end
  rescue
    _ -> :empty
  end

  defp read_last_block_from_plain(path) do
    with {:ok, %File.Stat{size: size}} when size > 0 <- File.stat(path),
         {:ok, io} <- File.open(path, [:read, :binary]),
         {:ok, line} <- read_last_non_empty_line(io, size, ""),
         {:ok, %{"number" => number}} when is_integer(number) <- Jason.decode(line) do
      File.close(io)
      {:ok, number}
    else
      _ -> :empty
    end
  end

  defp read_last_non_empty_line(io, pos, acc) when pos <= 0 do
    File.close(io)

    case String.trim(acc) do
      "" -> :empty
      trimmed -> {:ok, trimmed |> String.split("\n", trim: true) |> List.last()}
    end
  end

  defp read_last_non_empty_line(io, pos, acc) do
    read_size = min(@chunk_size, pos)
    new_pos = pos - read_size

    case :file.pread(io, new_pos, read_size) do
      {:ok, chunk} ->
        combined = chunk <> acc
        lines = combined |> String.trim_trailing("\n") |> String.split("\n")

        if length(lines) > 1 do
          File.close(io)
          {:ok, List.last(lines)}
        else
          read_last_non_empty_line(io, new_pos, combined)
        end

      _ ->
        File.close(io)
        :empty
    end
  end
end
