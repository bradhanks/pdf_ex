defmodule PdfEx.ResolverDirtyTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder
  alias PdfEx.Resolver

  defp open_one_object! do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.build()

    {:ok, doc} = PdfEx.open(bytes)
    doc
  end

  test "a {:update, value} dirty entry wins over the parsed object" do
    doc = open_one_object!()
    dirtied = %{doc | dirty_objects: %{{2, 0} => {:update, %{Type: :Pages, Count: 9}}}}
    assert {:ok, %{Count: 9}} = Resolver.resolve(dirtied, {2, 0})
  end

  test "a :free dirty entry resolves as a free-object error" do
    doc = open_one_object!()
    dirtied = %{doc | dirty_objects: %{{2, 0} => :free}}
    assert {:error, {:free_object, {2, 0}}} = Resolver.resolve(dirtied, {2, 0})
  end

  test "untouched objects resolve from source as before" do
    doc = open_one_object!()
    dirtied = %{doc | dirty_objects: %{{2, 0} => :free}}
    assert {:ok, %{Type: :Catalog}} = Resolver.resolve(dirtied, {1, 0})
  end
end
