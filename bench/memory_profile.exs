#!/usr/bin/env elixir
# Memory profiling benchmark for pdf_ex.
#
# Usage:
#   mix run bench/memory_profile.exs
#
# Reports heap and binary-heap deltas (in bytes) for key operations.
# Run with MIX_ENV=dev. No external tools required — uses built-in
# :erlang.process_info and :erlang.memory().
#
# What this measures
# ------------------
#   heap_words  — words on the process heap (includes live terms)
#   binary_vheap — reference-counted binaries (large binaries > 64 bytes)
#
# The binary_vheap is the important one for pdf_ex: it reveals whether
# sub-binary references are pinning the source PDF in memory.

Code.require_file("test/support/pdf_builder.ex")
alias PdfEx.Support.PdfBuilder

# ---------------------------------------------------------------------------
# PDF fixture generators
# ---------------------------------------------------------------------------

defmodule Bench.Gen do
  @words ~w(Lorem ipsum dolor sit amet consectetur adipiscing elit sed do
            eiusmod tempor incididunt ut labore et dolore magna aliqua)

  def pdf(n_pages) do
    # Objects are interleaved: [page_dict, content_stream, page_dict, …]
    # Page dict for page i = object (3 + 2*(i-1))
    # Stream for page i     = object (4 + 2*(i-1))

    kids =
      Enum.map_join(1..n_pages, " ", fn i -> "#{3 + 2 * (i - 1)} 0 R" end)

    base =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count #{n_pages} /Kids [#{kids}] >>")

    Enum.reduce(1..n_pages, base, fn i, b ->
      stream_id = 4 + 2 * (i - 1)

      b
      |> PdfBuilder.add_object("""
      << /Type /Page /Parent 2 0 R \
      /MediaBox [0 0 612 792] \
      /Resources << >> \
      /Contents #{stream_id} 0 R >>
      """)
      |> PdfBuilder.add_stream_object(page_content(i))
    end)
    |> PdfBuilder.build()
  end

  defp page_content(page_num) do
    lines =
      Enum.map(1..25, fn row ->
        words = Enum.take(Stream.cycle(@words), 8) |> Enum.join(" ")
        y = 750 - row * 28
        "BT\n1 0 0 1 72 #{y} Tm\n(Page #{page_num}: #{words}) Tj\nET"
      end)

    Enum.join(lines, "\n")
  end
end

# ---------------------------------------------------------------------------
# Measurement helpers
# ---------------------------------------------------------------------------

defmodule Bench do
  @wordsize :erlang.system_info(:wordsize)

  def snapshot do
    :erlang.garbage_collect()
    info = :erlang.process_info(self(), [:heap_size, :binary])
    heap_bytes = info[:heap_size] * @wordsize

    bin_bytes =
      (info[:binary] || [])
      |> Enum.reduce(0, fn {_ref, size, _count}, acc -> acc + size end)

    {heap_bytes, bin_bytes}
  end

  def measure(label, fun) do
    {h0, b0} = snapshot()
    result = fun.()
    {h1, b1} = snapshot()

    IO.puts("""
      #{label}
        heap delta : #{fmt(h1 - h0)}
        binary heap: #{fmt(b1 - b0)}  (ref-counted, > 64 B)
    """)

    result
  end

  def fmt(n) when n < 0, do: "-#{fmt(-n)}"
  def fmt(n) when n < 1_024, do: "#{n} B"
  def fmt(n) when n < 1_048_576, do: "#{Float.round(n / 1_024, 1)} KB"
  def fmt(n), do: "#{Float.round(n / 1_048_576, 2)} MB"
end

# ---------------------------------------------------------------------------
# Generate test fixtures
# ---------------------------------------------------------------------------

IO.puts("=== pdf_ex memory profile ===\n")
IO.puts("Generating PDFs…")

small = Bench.Gen.pdf(10)
medium = Bench.Gen.pdf(100)

IO.puts("  10-page PDF : #{Bench.fmt(byte_size(small))}")
IO.puts("  100-page PDF: #{Bench.fmt(byte_size(medium))}\n")

# ---------------------------------------------------------------------------
# open/1 — parse xref + trailer only, no object resolution
# ---------------------------------------------------------------------------

IO.puts("--- PdfEx.open/1 ---\n")

doc_small =
  Bench.measure("open (10 pages)", fn ->
    {:ok, doc} = PdfEx.open(small)
    doc
  end)

doc_medium =
  Bench.measure("open (100 pages)", fn ->
    {:ok, doc} = PdfEx.open(medium)
    doc
  end)

# ---------------------------------------------------------------------------
# pages/1 — walk page tree, resolve all page dicts
# ---------------------------------------------------------------------------

IO.puts("--- PdfEx.pages/1 ---\n")

Bench.measure("pages (10 pages)", fn ->
  PdfEx.pages(doc_small)
end)

Bench.measure("pages (100 pages)", fn ->
  PdfEx.pages(doc_medium)
end)

# ---------------------------------------------------------------------------
# extract_text/1 — full pipeline: page walk + content stream + layout
# ---------------------------------------------------------------------------

IO.puts("--- PdfEx.extract_text/1 ---\n")

Bench.measure("extract_text (10 pages)", fn ->
  PdfEx.extract_text(doc_small)
end)

Bench.measure("extract_text (100 pages)", fn ->
  PdfEx.extract_text(doc_medium)
end)

# ---------------------------------------------------------------------------
# Binary-copy boundary analysis
# ---------------------------------------------------------------------------

IO.puts("""
=== binary.copy boundary notes ===

Binaries copied (intentional — prevent source-PDF pinning if doc is discarded):
  Parser.maybe_parse_stream  : raw stream bytes  binary_part/3 → :binary.copy
  Resolver.maybe_resolve_length: trimmed stream  binary_part/3 → :binary.copy

Binaries NOT copied (removed — these are already fresh allocations):
  Lexer.finish_name      : built by list accumulation → :binary.list_to_bin (no sub-binary)
  Lexer literal strings  : built by list accumulation → :binary.list_to_bin (no sub-binary)
  Lexer hex strings      : decoded by Base.decode16! → already a new binary

Rule of thumb:
  Copy when: binary_part/3 or binary_part/2 produces a sub-binary stored
             in a struct field that may outlive the original source binary.
  Skip when: the binary is the result of accumulation, decoding, or
             decompression — it's already an independent allocation.
""")
