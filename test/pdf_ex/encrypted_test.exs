defmodule PdfEx.EncryptedTest do
  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfBuilder

  # Encryption is unsupported (README promise): surface a clear, immediate
  # error at open instead of silently returning garbage from every
  # downstream string/stream read.
  test "a document with /Encrypt in the trailer errors clearly at open" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.add_object("<< /Filter /Standard /V 2 /R 3 >>")
      |> PdfBuilder.with_trailer_extra("/Encrypt 3 0 R")
      |> PdfBuilder.build()

    assert {:error, %PdfEx.Error{reason: :encrypted_pdf}} = PdfEx.open(bytes)
  end

  test "unencrypted documents are unaffected" do
    bytes =
      PdfBuilder.new()
      |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfBuilder.build()

    assert {:ok, _doc} = PdfEx.open(bytes)
  end
end
