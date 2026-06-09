defmodule PdfEx.XRef.StartxrefRecoveryTest do
  use ExUnit.Case, async: true

  # Found by the real-PDF corpus: a hand-built PDF whose startxref points 4
  # bytes PAST the `xref` keyword (at the subsection header). Viewers recover
  # by scanning back for the keyword; so do we (bounded window).
  defp mispointed_pdf do
    header = "%PDF-1.4\n"

    body =
      "1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n" <>
        "2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n" <>
        "3 0 obj<</Type/Page/MediaBox[0 0 612 792]/Parent 2 0 R>>endobj\n"

    xref_at = byte_size(header) + byte_size(body)

    xref =
      "xref\n0 4\n" <>
        "0000000000 65535 f\n" <>
        "0000000009 00000 n\n" <>
        "0000000052 00000 n\n" <>
        "0000000101 00000 n\n" <>
        "trailer<</Size 4/Root 1 0 R>>\n"

    # startxref deliberately points past "xref\n" at the "0 4" header line.
    header <> body <> xref <> "startxref\n#{xref_at + 5}\n%%EOF\n"
  end

  test "open recovers from a startxref that misses the xref keyword" do
    {:ok, doc} = PdfEx.open(mispointed_pdf())

    assert doc.xref_style == :classic
    assert {:ok, 1} = PdfEx.page_count(doc)
    assert {:ok, %{Type: :Catalog}} = PdfEx.Resolver.resolve(doc, {1, 0})
  end
end
