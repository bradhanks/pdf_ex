defmodule PdfEx.XRef.StreamBuilder do
  @moduledoc "Builds a PDF 1.5+ xref stream object for an incremental update."

  alias PdfEx.COS.{Stream, Name}

  @w [1, 4, 2]

  @spec build_xref_stream(
          %{{pos_integer(), non_neg_integer()} => non_neg_integer() | :free},
          pos_integer(),
          map()
        ) :: Stream.t()
  def build_xref_stream(offsets, new_obj_id, trailer) do
    sorted = Enum.sort_by(offsets, fn {{id, _gen}, _v} -> id end)

    payload = Enum.reduce(sorted, <<>>, fn entry, acc -> acc <> pack(entry) end)

    index = Enum.flat_map(sorted, fn {{id, _gen}, _v} -> [id, 1] end)
    compressed = :zlib.compress(payload)

    dict =
      trailer
      |> Map.put(:Type, %Name{value: "XRef"})
      |> Map.put(:W, @w)
      |> Map.put(:Index, index)
      |> Map.put(:Size, new_obj_id + 1)
      |> Map.put(:Filter, %Name{value: "FlateDecode"})
      |> Map.put(:Length, byte_size(compressed))

    %Stream{dictionary: dict, raw_bytes: compressed}
  end

  # Gen 65535 marks an object never to be reused (§7.5.4); without the clamp
  # the 16-bit field wraps 65536 -> 0, advertising the dead slot as reusable.
  defp pack({{_id, gen}, :free}), do: <<0, 0::32, min(gen + 1, 65535)::16>>
  defp pack({{_id, gen}, offset}) when is_integer(offset), do: <<1, offset::32, gen::16>>
end
