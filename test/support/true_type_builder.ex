defmodule PdfEx.Support.TrueTypeBuilder do
  @moduledoc """
  Builds minimal valid TrueType (sfnt) fonts for subset tests.

  Lazy checksums (0) in the directory — the subsetter recomputes them and the
  parser ignores input checksums. Glyphs are opaque blobs; a composite is built
  explicitly so closure can be exercised.
  """

  # A simple glyph: numberOfContours=1, 8-byte bbox, then opaque payload.
  def simple_glyph(payload \\ "abcd"),
    do: <<1::signed-16, 0::16, 0::16, 0::16, 0::16>> <> payload

  # A composite glyph referencing `component` (flags=0 -> 2 arg bytes, no scale,
  # no MORE_COMPONENTS).
  def composite_glyph(component),
    do: <<-1::signed-16, 0::16, 0::16, 0::16, 0::16, 0x0000::16, component::16, 0, 0>>

  @doc "glyphs: list of glyf record binaries (index = glyph id; \"\" = empty)."
  def build(glyphs, opts \\ []) do
    padded = Enum.map(glyphs, &pad_even/1)
    cumulative = Enum.scan(padded, 0, fn b, acc -> acc + byte_size(b) end)
    offsets = [0 | cumulative]
    glyf = IO.iodata_to_binary(padded)
    loca = for o <- offsets, into: <<>>, do: <<div(o, 2)::16>>
    num_glyphs = length(glyphs)

    default_head =
      <<0x00010000::32, 0::32, 0::32, 0x5F0F3CF5::32, 0::16, 1000::16, 0::64, 0::64, 0::signed-16,
        0::signed-16, 0::signed-16, 0::signed-16, 0::16, 8::16, 2::signed-16, 0::signed-16,
        0::signed-16>>

    # Tests may inject a hostile (e.g. truncated) head table to exercise guards.
    head = Keyword.get(opts, :head, default_head)

    maxp = <<0x00010000::32, num_glyphs::16, 0::size(26)-unit(8)>>

    tables =
      [{"head", head}, {"maxp", maxp}, {"loca", loca}, {"glyf", glyf}] ++
        Keyword.get(opts, :extra, [])

    emit(tables)
  end

  defp emit(tables) do
    ordered = Enum.sort_by(tables, &elem(&1, 0))
    n = length(ordered)
    dir_size = 12 + 16 * n

    {entries, blob, _} =
      Enum.reduce(ordered, {[], <<>>, dir_size}, fn {tag, bytes}, {es, acc, off} ->
        p = pad4(bytes)
        e = <<tag::binary, 0::32, off::32, byte_size(bytes)::32>>
        {[e | es], acc <> p, off + byte_size(p)}
      end)

    offset_table = <<0x00010000::32, n::16, 0::16, 0::16, 0::16>>
    offset_table <> IO.iodata_to_binary(Enum.reverse(entries)) <> blob
  end

  defp pad_even(b), do: if(rem(byte_size(b), 2) == 1, do: b <> <<0>>, else: b)
  defp pad4(b), do: b <> :binary.copy(<<0>>, rem(4 - rem(byte_size(b), 4), 4))
end
