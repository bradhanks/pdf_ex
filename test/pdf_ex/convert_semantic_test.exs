defmodule PdfEx.ConvertSemanticTest do
  use ExUnit.Case, async: true

  alias PdfEx.Convert
  alias PdfEx.Support.PdfFixtures

  test "semantic mode classifies rows and tags them with data-uids" do
    {:ok, doc} = PdfEx.open(PdfFixtures.semantic_page())
    {:ok, html} = Convert.to_html(doc, mode: :semantic)

    # 24pt title vs 10pt body -> heading
    assert html =~ ~r/<h[12] data-uids="[^"]+">Title<\/h[12]>/
    assert html =~ ~r/<p data-uids="[^"]+">Body text here<\/p>/
    assert html =~ ~r/<li data-uids="[^"]+">/
    # every block carries at least one uid
    assert html =~ "data-uids=\"p_3_g_0"
  end

  test "unsupported mode still errors" do
    {:ok, doc} = PdfEx.open(PdfFixtures.semantic_page())
    assert {:error, _} = Convert.to_html(doc, mode: :bogus)
  end
end
