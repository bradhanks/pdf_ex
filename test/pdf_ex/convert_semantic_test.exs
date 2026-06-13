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

  describe "semantic_ops/3 (reverse diff)" do
    alias PdfEx.{Glyphs, Op}

    defp two_run_uids do
      {:ok, doc} = PdfEx.open(PdfFixtures.two_run_line())
      {:ok, indexed} = Glyphs.index(doc)
      glyphs = indexed.glyphs |> Map.values() |> List.flatten() |> Enum.sort_by(& &1.x)
      {doc, Enum.map(glyphs, & &1.id)}
    end

    test "no change -> no ops" do
      {doc, uids} = two_run_uids()
      assert {:ok, []} = Convert.semantic_ops(doc, uids, "Hello World")
    end

    test "editing only the second run yields one UpdateText for that run" do
      {doc, uids} = two_run_uids()
      assert {:ok, [%Op.UpdateText{text: "Earth"}]} = Convert.semantic_ops(doc, uids, "Hello Earth")
    end

    test "editing only the first run yields one UpdateText for that run" do
      {doc, uids} = two_run_uids()
      assert {:ok, [%Op.UpdateText{text: "Hi"}]} = Convert.semantic_ops(doc, uids, "Hi World")
    end
  end
end
