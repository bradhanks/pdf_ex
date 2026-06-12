defmodule PdfExTest do
  use ExUnit.Case, async: true

  alias PdfEx.Support.PdfBuilder
  alias PdfEx.COS.Reference

  # ---------------------------------------------------------------------------
  # PDF fixtures
  # ---------------------------------------------------------------------------

  defp minimal_pdf do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object("<< /Type /Page /MediaBox [0 0 612 792] /Resources << >> >>")
    |> PdfBuilder.build()
  end

  defp single_page_pdf do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 1 /Kids [3 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT\n1 0 0 1 100 700 Tm\n(Hello World) Tj\nET\n")
    |> PdfBuilder.build()
  end

  defp two_page_pdf do
    PdfBuilder.new()
    |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
    |> PdfBuilder.add_object("<< /Type /Pages /Count 2 /Kids [3 0 R 5 0 R] >>")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> /Contents 4 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT\n1 0 0 1 100 700 Tm\n(Page One) Tj\nET\n")
    |> PdfBuilder.add_object(
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> /Contents 6 0 R >>"
    )
    |> PdfBuilder.add_stream_object("BT\n1 0 0 1 100 700 Tm\n(Page Two) Tj\nET\n")
    |> PdfBuilder.build()
  end

  # ---------------------------------------------------------------------------
  # PdfEx.open/1
  # ---------------------------------------------------------------------------

  describe "PdfEx.open/1" do
    test "rejects non-PDF data" do
      assert {:error, %PdfEx.Error{reason: :not_a_pdf}} = PdfEx.open("not a pdf")
    end

    test "opens a minimal valid PDF" do
      assert {:ok, doc} = PdfEx.open(minimal_pdf())
      assert is_map(doc.xref_map)
      assert map_size(doc.xref_map) > 0
    end

    test "trailer has correct /Size" do
      {:ok, doc} = PdfEx.open(minimal_pdf())
      assert doc.trailer[:Size] == 4
    end

    test "trailer has /Root reference" do
      {:ok, doc} = PdfEx.open(minimal_pdf())
      assert %Reference{id: 1, gen: 0} = doc.trailer[:Root]
    end
  end

  # ---------------------------------------------------------------------------
  # PdfEx.Resolver.resolve/2
  # ---------------------------------------------------------------------------

  describe "PdfEx.Resolver.resolve/2" do
    setup do
      {:ok, doc} = PdfEx.open(minimal_pdf())
      {:ok, doc: doc}
    end

    test "resolves the catalog", %{doc: doc} do
      assert {:ok, catalog} = PdfEx.Resolver.resolve(doc, {1, 0})
      assert catalog[:Type] == :Catalog
    end

    test "catalog pages pointer is a reference", %{doc: doc} do
      {:ok, catalog} = PdfEx.Resolver.resolve(doc, {1, 0})
      assert %Reference{id: 2, gen: 0} = catalog[:Pages]
    end

    test "resolves the pages node", %{doc: doc} do
      assert {:ok, pages} = PdfEx.Resolver.resolve(doc, {2, 0})
      assert pages[:Type] == :Pages
      assert pages[:Count] == 1
    end

    test "resolves a page leaf", %{doc: doc} do
      assert {:ok, page} = PdfEx.Resolver.resolve(doc, {3, 0})
      assert page[:Type] == :Page
      assert page[:MediaBox] == [0, 0, 612, 792]
    end

    test "returns error for non-existent object", %{doc: doc} do
      assert {:error, {:object_not_found, {999, 0}}} = PdfEx.Resolver.resolve(doc, {999, 0})
    end
  end

  # ---------------------------------------------------------------------------
  # PdfEx.page_count/1
  # ---------------------------------------------------------------------------

  describe "PdfEx.page_count/1" do
    test "returns the page count from the Pages node" do
      {:ok, doc} = PdfEx.open(minimal_pdf())
      assert {:ok, 1} = PdfEx.page_count(doc)
    end

    test "returns count for two-page PDF" do
      {:ok, doc} = PdfEx.open(two_page_pdf())
      assert {:ok, 2} = PdfEx.page_count(doc)
    end
  end

  # ---------------------------------------------------------------------------
  # PdfEx.pages/1
  # ---------------------------------------------------------------------------

  describe "PdfEx.pages/1" do
    test "returns one page struct for single-page PDF" do
      {:ok, doc} = PdfEx.open(single_page_pdf())
      assert {:ok, [page]} = PdfEx.pages(doc)
      assert %PdfEx.PageTree.Page{} = page
    end

    test "page has correct mediabox" do
      {:ok, doc} = PdfEx.open(single_page_pdf())
      {:ok, [page]} = PdfEx.pages(doc)
      assert page.mediabox == [0, 0, 612, 792]
    end

    test "page has resources map" do
      {:ok, doc} = PdfEx.open(single_page_pdf())
      {:ok, [page]} = PdfEx.pages(doc)
      assert is_map(page.resources)
    end

    test "page has contents reference list" do
      {:ok, doc} = PdfEx.open(single_page_pdf())
      {:ok, [page]} = PdfEx.pages(doc)
      assert is_list(page.contents)
      assert length(page.contents) == 1
      assert %Reference{} = hd(page.contents)
    end

    test "returns two pages for two-page PDF" do
      {:ok, doc} = PdfEx.open(two_page_pdf())
      assert {:ok, pages} = PdfEx.pages(doc)
      assert length(pages) == 2
      assert Enum.all?(pages, &match?(%PdfEx.PageTree.Page{}, &1))
    end
  end

  # ---------------------------------------------------------------------------
  # PdfEx.extract_text/1
  # ---------------------------------------------------------------------------

  describe "PdfEx.extract_text/1" do
    test "extracts text from single-page PDF" do
      {:ok, doc} = PdfEx.open(single_page_pdf())
      assert {:ok, text} = PdfEx.extract_text(doc)
      assert String.contains?(text, "Hello World")
    end

    test "extracts text from all pages with page break separator" do
      {:ok, doc} = PdfEx.open(two_page_pdf())
      assert {:ok, text} = PdfEx.extract_text(doc)
      assert String.contains?(text, "Page One")
      assert String.contains?(text, "Page Two")
      assert String.contains?(text, "Page Break")
    end

    test "returns empty string for PDF with no text content" do
      {:ok, doc} = PdfEx.open(minimal_pdf())
      assert {:ok, text} = PdfEx.extract_text(doc)
      assert text == ""
    end
  end

  # ---------------------------------------------------------------------------
  # PdfEx.extract_text/2 (single page)
  # ---------------------------------------------------------------------------

  describe "PdfEx.extract_text/2" do
    test "extracts text from first page only" do
      {:ok, doc} = PdfEx.open(two_page_pdf())
      assert {:ok, text} = PdfEx.extract_text(doc, 1)
      assert String.contains?(text, "Page One")
      refute String.contains?(text, "Page Two")
    end

    test "extracts text from second page only" do
      {:ok, doc} = PdfEx.open(two_page_pdf())
      assert {:ok, text} = PdfEx.extract_text(doc, 2)
      assert String.contains?(text, "Page Two")
      refute String.contains?(text, "Page One")
    end

    test "returns error for out-of-range page number" do
      {:ok, doc} = PdfEx.open(single_page_pdf())
      assert {:error, %PdfEx.Error{reason: :page_out_of_range}} = PdfEx.extract_text(doc, 99)
    end
  end
end
