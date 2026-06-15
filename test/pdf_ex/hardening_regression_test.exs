defmodule PdfEx.HardeningRegressionTest do
  @moduledoc """
  Regression tests for hostile-input crash paths and round-trip correctness
  holes found in the 2026-06-12 foundation audit. Each test names the file
  it guards.
  """
  use ExUnit.Case, async: true

  alias PdfEx.{Convert, Document, Error, Glyphs, PageTree, Resolver, Serializer}
  alias PdfEx.COS.{Lexer, Name, Reference, Stream}
  alias PdfEx.COS.Serializer, as: COS
  alias PdfEx.Content.Tokens
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.XRef.{Builder, StreamBuilder, StreamParser}

  # ---------------------------------------------------------------------------
  # resolver.ex — indirect /Length cycles must trip the recursion guard
  # ---------------------------------------------------------------------------

  describe "indirect /Length cycles (resolver.ex)" do
    test "stream whose /Length references itself resolves without looping" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
        |> PdfBuilder.add_object("<< /Length 3 0 R >>\nstream\nBT ET\nendstream")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)

      task = Task.async(fn -> Resolver.resolve(doc, {3, 0}) end)
      assert {:ok, %Stream{}} = Task.await(task, 2_000)
    end

    test "two streams whose /Length entries reference each other resolve without looping" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
        |> PdfBuilder.add_object("<< /Length 4 0 R >>\nstream\nBT ET\nendstream")
        |> PdfBuilder.add_object("<< /Length 3 0 R >>\nstream\nBT ET\nendstream")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)

      task = Task.async(fn -> Resolver.resolve(doc, {3, 0}) end)
      assert {:ok, %Stream{}} = Task.await(task, 2_000)
    end
  end

  # ---------------------------------------------------------------------------
  # xref/stream_parser.ex — hostile /Size, /Index must not spin or raise
  # ---------------------------------------------------------------------------

  describe "hostile xref-stream dictionaries (xref/stream_parser.ex)" do
    test "huge /Size over a tiny payload returns promptly" do
      payload = <<1, 0::32, 0::16>>

      bin =
        "1 0 obj\n<< /Type /XRef /Size 4000000000 /W [1 4 2] " <>
          "/Length #{byte_size(payload)} >>\nstream\n" <>
          payload <> "\nendstream\nendobj"

      task = Task.async(fn -> StreamParser.parse(bin, 0) end)
      assert {:ok, entries, _dict} = Task.await(task, 2_000)
      assert map_size(entries) == 1
    end

    test "huge /Index count over a tiny payload returns promptly" do
      payload = <<1, 0::32, 0::16>>

      bin =
        "1 0 obj\n<< /Type /XRef /Size 1 /W [1 4 2] /Index [0 4000000000] " <>
          "/Length #{byte_size(payload)} >>\nstream\n" <>
          payload <> "\nendstream\nendobj"

      task = Task.async(fn -> StreamParser.parse(bin, 0) end)
      assert {:ok, entries, _dict} = Task.await(task, 2_000)
      assert map_size(entries) == 1
    end

    test "non-integer /Index first-id is skipped, not a crash" do
      payload = <<1, 0::32, 0::16>>

      bin =
        "1 0 obj\n<< /Type /XRef /Size 1 /W [1 4 2] /Index [(x) 2 0 1] " <>
          "/Length #{byte_size(payload)} >>\nstream\n" <>
          payload <> "\nendstream\nendobj"

      assert {:ok, entries, _dict} = StreamParser.parse(bin, 0)
      assert map_size(entries) == 1
    end
  end

  describe "negative indirect /Length (resolver.ex)" do
    test "stream whose /Length resolves to a negative integer does not raise" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
        |> PdfBuilder.add_object("<< /Length 4 0 R >>\nstream\nBT ET\nendstream")
        |> PdfBuilder.add_object("-5")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, %Stream{}} = Resolver.resolve(doc, {3, 0})
    end
  end

  describe "scalar (non-list) /Index in an xref stream (xref/stream_parser.ex)" do
    test "a scalar /Index does not raise FunctionClauseError" do
      payload = <<1, 0::32, 0::16>>

      bin =
        "1 0 obj\n<< /Type /XRef /Size 1 /W [1 4 2] /Index 5 " <>
          "/Length #{byte_size(payload)} >>\nstream\n" <>
          payload <> "\nendstream\nendobj"

      assert {:ok, _entries, _dict} = StreamParser.parse(bin, 0)
    end
  end

  describe "short TrueType head table (font/surgery.ex)" do
    test "subset_truetype on a font with a < 52-byte head errors, not MatchError" do
      alias PdfEx.Font.Surgery
      alias PdfEx.Support.TrueTypeBuilder, as: TT

      font = TT.build(["", TT.simple_glyph("g1xx")], head: <<0, 1, 2>>)
      assert {:error, :malformed_font} = Surgery.subset_truetype(font, [1])
    end

    test "valid_checksum? on a font with a truncated head returns false, not a raise" do
      alias PdfEx.Font.Surgery
      alias PdfEx.Support.TrueTypeBuilder, as: TT

      font = TT.build(["", TT.simple_glyph("g1xx")], head: <<0, 1, 2>>)
      assert Surgery.valid_checksum?(font) == false
    end
  end

  describe "decompression bomb cap (filter/flate_decode.ex)" do
    test "output exceeding the configured cap returns an error, not OOM" do
      alias PdfEx.Filter.FlateDecode

      original = Application.get_env(:pdf_ex, :max_decompressed_bytes)
      Application.put_env(:pdf_ex, :max_decompressed_bytes, 1_000)
      on_exit(fn -> restore_env(:max_decompressed_bytes, original) end)

      compressed = :zlib.compress(:binary.copy(<<0>>, 100_000))
      assert {:error, :decompression_limit} = FlateDecode.decode(compressed, nil)
    end

    test "output within the cap still decodes" do
      alias PdfEx.Filter.FlateDecode

      compressed = :zlib.compress("hello world")
      assert {:ok, "hello world"} = FlateDecode.decode(compressed, nil)
    end
  end

  describe "xref-stream offsets beyond 4 GiB (xref/stream_builder.ex)" do
    test "a >4GiB offset widens /W and round-trips without truncation" do
      big = 5_000_000_000

      %Stream{dictionary: dict, raw_bytes: compressed} =
        StreamBuilder.build_xref_stream(%{{4, 0} => big}, 5, %{})

      [1, ow, 2] = dict[:W]
      assert ow >= 5

      <<1, offset::size(ow)-unit(8), 0::16>> = :zlib.uncompress(compressed)
      assert offset == big
    end
  end

  describe ":full mode dangling references (serializer.ex)" do
    test "a reference to an unresolvable object becomes null, not a dangling ref" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R /Ghost 99 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      out = Serializer.serialize(doc, mode: :full)

      # The renumbered output must not carry a reference to the dropped object.
      refute out =~ "99 0 R"
      assert {:ok, _reopened} = PdfEx.open(out)
    end
  end

  describe "non-numeric MediaBox element (convert.ex)" do
    test "to_html does not raise when a MediaBox element is an indirect reference" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
        |> PdfBuilder.add_object(
          "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 5 0 R] " <>
            "/Resources << >> /Contents 4 0 R >>"
        )
        |> PdfBuilder.add_stream_object("BT ET")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, _html} = Convert.to_html(doc)
    end
  end

  # ---------------------------------------------------------------------------
  # pdf_ex.ex / page_tree.ex — non-dict /Root and /Pages must error, not raise
  # ---------------------------------------------------------------------------

  describe "non-dict /Root and /Pages (pdf_ex.ex, page_tree.ex)" do
    test "scalar catalog returns error tuples" do
      pdf = PdfBuilder.new() |> PdfBuilder.add_object("42") |> PdfBuilder.build()
      {:ok, doc} = PdfEx.open(pdf)

      assert {:error, %Error{}} = PdfEx.page_count(doc)
      assert {:error, %Error{}} = PdfEx.pages(doc)
      assert {:error, :cannot_walk_page_tree} = PageTree.root_pages_ref(doc)
    end

    test "stream-object catalog returns error tuples" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Length 5 >>\nstream\nhello\nendstream")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)

      assert {:error, %Error{}} = PdfEx.page_count(doc)
      assert {:error, %Error{}} = PdfEx.pages(doc)
      assert {:error, :cannot_walk_page_tree} = PageTree.root_pages_ref(doc)
    end

    test "scalar /Pages node returns error from page_count, empty walk" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("7")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)

      assert {:error, %Error{}} = PdfEx.page_count(doc)
      assert {:ok, []} = PdfEx.pages(doc)
    end

    test "non-integer /Count yields 0, not a wrong-typed ok" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count (two) /Kids [] >>")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, 0} = PdfEx.page_count(doc)
    end

    test "page /Resources resolving to a stream object does not crash extract_text" do
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
        |> PdfBuilder.add_object(
          "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
            "/Resources 5 0 R /Contents 4 0 R >>"
        )
        |> PdfBuilder.add_stream_object("BT /F1 12 Tf 10 20 Td (A) Tj ET")
        |> PdfBuilder.add_object("<< /Length 2 >>\nstream\nAB\nendstream")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, _text} = PdfEx.extract_text(doc)
    end
  end

  # ---------------------------------------------------------------------------
  # convert.ex — malformed positioning operands must error, not MatchError
  # ---------------------------------------------------------------------------

  describe "malformed positioning operands (convert.ex)" do
    test "Td with wrong arity yields :unpatchable, not a raise" do
      pdf = glyph_pdf("BT /F1 12 Tf 100 Td (x) Tj ET")
      {:ok, doc} = PdfEx.open(pdf)

      {:ok, indexed} = Glyphs.index(doc)
      [g | _] = indexed.glyphs |> Map.values() |> List.flatten()

      assert {:error, %Error{reason: :unpatchable}} =
               Convert.apply_visual_mutation(doc, g.id, %{x: g.x + 5, y: g.y + 5})
    end

    test "Tm with wrong arity yields :unpatchable, not a raise" do
      pdf = glyph_pdf("BT /F1 12 Tf 1 0 0 1 40 Tm (B) Tj ET")
      {:ok, doc} = PdfEx.open(pdf)

      {:ok, indexed} = Glyphs.index(doc)
      [g | _] = indexed.glyphs |> Map.values() |> List.flatten()

      assert {:error, %Error{reason: :unpatchable}} =
               Convert.apply_visual_mutation(doc, g.id, %{x: g.x + 5, y: g.y + 5})
    end
  end

  # ---------------------------------------------------------------------------
  # content/tokens.ex — array nesting depth must be bounded
  # ---------------------------------------------------------------------------

  describe "content operator registry (content/tokens.ex)" do
    test "standard operators (incl. ones the interpreter ignores) are registered as atoms" do
      for op <- [:BDC, :EMC, :Tz, :Ts, :Do, :d0, :"f*", :"T*", :BX] do
        assert op in Tokens.known_operators()
      end
    end

    test "a registered operator lexes as an atom, not a binary" do
      [op] = Tokens.parse_ops("/Span << >> BDC")
      assert op.operator == :BDC
    end
  end

  describe "content-stream array nesting (content/tokens.ex)" do
    test "pathological nesting depth is capped" do
      bin = String.duplicate("[", 300) <> "1" <> String.duplicate("]", 300) <> " Tj"
      [op | _] = Tokens.parse_ops(bin)

      assert nesting_depth(op.operands) <= 150
    end
  end

  # ---------------------------------------------------------------------------
  # cos/pdf_string.ex — control bytes must survive re-serialization
  # ---------------------------------------------------------------------------

  describe "literal-string escaping (cos/pdf_string.ex)" do
    test "CR, LF and control shorthands are escaped" do
      assert COS.serialize_val(<<13>>) == "(\\r)"
      assert COS.serialize_val(<<13, 10>>) == "(\\r\\n)"
      assert COS.serialize_val(<<9, 8, 12>>) == "(\\t\\b\\f)"
    end

    test "serialized strings round-trip through the lexer byte-for-byte" do
      for bytes <- [<<13>>, <<13, 10>>, <<10, 13>>, "a\\b(c)", <<0, 255, 13>>] do
        out = COS.serialize_val(bytes)
        assert {:ok, {:literal_string, ^bytes}, _} = Lexer.tokenize_next(out, 0)
      end
    end
  end

  describe "negative lexer offset (cos/lexer.ex)" do
    test "tokenize_next on a negative offset returns :eof instead of raising" do
      assert Lexer.tokenize_next("hello", -5) == :eof
    end
  end

  describe "name #xx escapes (cos/lexer.ex, cos/serializer.ex)" do
    test "lexer decodes #xx escapes in names" do
      assert {:ok, {:name, "A B"}, _} = Lexer.tokenize_next("/A#20B ", 0)
      assert {:ok, {:name, "Pages"}, _} = Lexer.tokenize_next("/Pa#67es ", 0)
    end

    test "a lone # not followed by two hex digits stays literal" do
      assert {:ok, {:name, "A#Z"}, _} = Lexer.tokenize_next("/A#Z ", 0)
    end

    test "serializer escapes special chars; names round-trip through the lexer" do
      for value <- ["A B", "A#B", "a/b", "x(y)", "Type", "Helvetica"] do
        out = COS.serialize_val(%Name{value: value})
        assert {:ok, {:name, ^value}, _} = Lexer.tokenize_next(out <> " ", 0)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # cos/lexer.ex — spec-legal real forms must lex as numbers
  # ---------------------------------------------------------------------------

  describe "spec-legal real forms (cos/lexer.ex)" do
    test ".5, 4., -.002, +.5 lex as numbers" do
      assert {:ok, {:number, 0.5}, _} = Lexer.tokenize_next(".5 ", 0)
      assert {:ok, {:number, 4.0}, _} = Lexer.tokenize_next("4. ", 0)
      assert {:ok, {:number, -0.002}, _} = Lexer.tokenize_next("-.002 ", 0)
      assert {:ok, {:number, 0.5}, _} = Lexer.tokenize_next("+.5 ", 0)
    end

    test "content stream with a .5 operand keeps Td operands intact" do
      [op] = Tokens.parse_ops("0 .5 Td")
      assert op.operator == :Td
      assert op.operands == [{:number, 0}, {:number, 0.5}]
    end
  end

  # ---------------------------------------------------------------------------
  # cos/serializer.ex — float emission must never raise or use exponents
  # ---------------------------------------------------------------------------

  describe "float serialization limits (cos/serializer.ex)" do
    test "huge magnitudes serialize without raising or scientific notation" do
      for f <- [1.0e300, -1.0e300, 1.7e308] do
        out = COS.serialize_val(f)
        assert is_binary(out)
        refute out =~ "e"
        refute out =~ "E"
      end
    end
  end

  # ---------------------------------------------------------------------------
  # serializer.ex — incremental-update robustness
  # ---------------------------------------------------------------------------

  describe "incremental update robustness (serializer.ex)" do
    test "non-integer trailer /Size serializes in stream mode without raising" do
      doc = %Document{
        source: "%PDF-1.5\nx",
        revision_xref_offset: 0,
        xref_style: :stream,
        trailer: %{Size: %Reference{id: 5, gen: 0}, Root: %Reference{id: 1, gen: 0}},
        dirty_objects: %{{3, 0} => {:update, 42}}
      }

      out = Serializer.serialize(doc)
      assert is_binary(out)
    end

    test "update body starts on a fresh line when source lacks a trailing EOL" do
      src =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
        |> PdfBuilder.build()
        |> String.trim_trailing("\n")

      {:ok, doc} = PdfEx.open(src)

      doc =
        Document.commit_dirty(doc, %{
          {2, 0} => {:update, %{Type: :Pages, Count: 0, Kids: []}}
        })

      out = Serializer.serialize(doc)

      assert binary_part(out, byte_size(src), 1) == "\n"
      assert {:ok, reopened} = PdfEx.open(out)
      assert {:ok, %{Type: :Pages}} = Resolver.resolve(reopened, {2, 0})
    end
  end

  # ---------------------------------------------------------------------------
  # xref/builder.ex, xref/stream_builder.ex — free-entry generation clamp
  # ---------------------------------------------------------------------------

  describe "free-entry generation clamp (xref builders)" do
    test "classic table clamps generation at 65535" do
      table = Builder.build_classic_table(%{{5, 65535} => :free})
      assert table =~ " 65535 f"
      refute table =~ "65536"
    end

    test "xref stream clamps generation at 65535" do
      %Stream{raw_bytes: compressed} =
        StreamBuilder.build_xref_stream(%{{5, 65535} => :free}, 6, %{})

      assert <<0, 0::32, 65535::16>> = :zlib.uncompress(compressed)
    end
  end

  # ---------------------------------------------------------------------------
  # convert.ex — HTML output must not contain scientific notation
  # ---------------------------------------------------------------------------

  describe "HTML float formatting (convert.ex)" do
    test "visual HTML never contains scientific notation" do
      pdf = glyph_pdf("BT /F1 12 Tf 0.0000001 700 Td (A) Tj ET")
      {:ok, doc} = PdfEx.open(pdf)

      assert {:ok, html} = Convert.to_html(doc)
      refute html =~ ~r/\d[eE]-?\d/
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  defp glyph_pdf(content) do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] " <>
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object(content)
    |> PdfBuilder.add_object("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    |> PdfBuilder.build()
  end

  defp nesting_depth(l) when is_list(l),
    do: 1 + (l |> Enum.map(&nesting_depth/1) |> Enum.max(fn -> 0 end))

  defp nesting_depth({:array, l}), do: nesting_depth(l)
  defp nesting_depth(_), do: 0

  defp restore_env(key, nil), do: Application.delete_env(:pdf_ex, key)
  defp restore_env(key, value), do: Application.put_env(:pdf_ex, key, value)
end
