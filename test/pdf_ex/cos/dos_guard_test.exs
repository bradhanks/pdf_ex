defmodule PdfEx.COS.DosGuardTest do
  use ExUnit.Case, async: true

  alias PdfEx.COS.Parser

  describe "COS parser depth limit" do
    test "parses legitimate nesting without error" do
      # 5 levels deep — well within the 512 limit
      bin = "<< /a << /b << /c << /d [1 2 3] >> >> >> >>"
      assert {:ok, result, _} = Parser.parse(bin, 0)
      assert result[:a][:b][:c][:d] == [1, 2, 3]
    end

    test "rejects dicts nested beyond max depth" do
      # Build a string with 600 nested opening dict markers
      deep = String.duplicate("<< /x ", 600) <> "1" <> String.duplicate(" >>", 600)
      assert {:error, :max_nesting_depth} = Parser.parse(deep, 0)
    end

    test "rejects arrays nested beyond max depth" do
      deep = String.duplicate("[", 600) <> "1" <> String.duplicate("]", 600)
      assert {:error, :max_nesting_depth} = Parser.parse(deep, 0)
    end

    test "rejects mixed dict/array nesting beyond max depth" do
      deep = String.duplicate("<< /x [", 300) <> "1" <> String.duplicate("] >>", 300)
      assert {:error, :max_nesting_depth} = Parser.parse(deep, 0)
    end

    test "parse_indirect_object rejects deeply nested value" do
      deep_value = String.duplicate("<< /x ", 600) <> "1" <> String.duplicate(" >>", 600)
      bin = "1 0 obj\n#{deep_value}\nendobj"
      assert {:error, :max_nesting_depth} = Parser.parse_indirect_object(bin, 0)
    end
  end

  describe "page tree depth limit" do
    test "flat page tree (1 level) is walked without error" do
      alias PdfEx.Support.PdfBuilder

      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
        |> PdfBuilder.add_object("<< /Type /Page /MediaBox [0 0 612 792] /Resources << >> >>")
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, [_page]} = PdfEx.pages(doc)
    end

    test "moderately nested page tree (3 levels) is walked" do
      alias PdfEx.Support.PdfBuilder

      # Root /Pages → intermediate /Pages → leaf /Page
      pdf =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [4 0 R] /Parent 2 0 R >>")
        |> PdfBuilder.add_object(
          "<< /Type /Page /MediaBox [0 0 612 792] /Resources << >> /Parent 3 0 R >>"
        )
        |> PdfBuilder.build()

      {:ok, doc} = PdfEx.open(pdf)
      assert {:ok, [_page]} = PdfEx.pages(doc)
    end
  end
end
