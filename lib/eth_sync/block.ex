defmodule EthSync.Block do
  @moduledoc false

  @derive Jason.Encoder
  @enforce_keys [:number, :hash, :timestamp, :transactions]
  defstruct [:number, :hash, :parent_hash, :timestamp, :gas_used, :gas_limit, :transactions]

  @spec from_rpc(map()) :: %EthSync.Block{
          gas_limit: nil | integer(),
          gas_used: nil | integer(),
          hash: any(),
          number: nil | integer(),
          parent_hash: any(),
          timestamp: nil | DateTime.t(),
          transactions: list()
        }
  def from_rpc(raw) when is_map(raw) do
    %__MODULE__{
      number: hex_to_int(raw["number"]),
      hash: raw["hash"],
      parent_hash: raw["parentHash"],
      timestamp: hex_to_datetime(raw["timestamp"]),
      gas_used: hex_to_int(raw["gasUsed"]),
      gas_limit: hex_to_int(raw["gasLimit"]),
      transactions: Enum.map(raw["transactions"] || [], &decode_tx/1)
    }
  end

  defp decode_tx(tx) when is_map(tx) do
    %{
      hash: tx["hash"],
      from: tx["from"],
      to: tx["to"],
      value_wei: hex_to_int(tx["value"]),
      nonce: hex_to_int(tx["nonce"]),
      gas: hex_to_int(tx["gas"]),
      gas_price: hex_to_int(tx["gasPrice"]),
      input: tx["input"]
    }
  end

  defp decode_tx(tx_hash) when is_binary(tx_hash), do: %{hash: tx_hash}

  defp hex_to_int("0x" <> hex) do
    case Integer.parse(hex, 16) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp hex_to_int(_), do: nil

  defp hex_to_datetime(hex) do
    case hex_to_int(hex) do
      nil -> nil
      unix -> DateTime.from_unix!(unix)
    end
  end
end
