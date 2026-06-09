defmodule PdfEx.COS.LexerDelimiterTest do
  use ExUnit.Case, async: true
  alias PdfEx.COS.Lexer
  alias PdfEx.Content.Interpreter

  # Found by the real-PDF corpus: `{`, `}`, and unbalanced `)` reached
  # parse_word, which returned an empty keyword WITHOUT advancing the offset —
  # an infinite loop for any consumer that retries at the returned offset.
  test "lone delimiters never yield a token at an unadvanced offset" do
    for bin <- ["{", "}", ")"] do
      case Lexer.tokenize_next(bin, 0) do
        {:ok, _token, next} -> assert next > 0, "offset did not advance for #{inspect(bin)}"
        {:error, _} -> :ok
        :eof -> :ok
      end
    end
  end

  @tag timeout: 5_000
  test "content streams containing PostScript braces terminate" do
    {:ok, doc} =
      PdfEx.Support.PdfBuilder.new()
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
      |> PdfEx.Support.PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
      |> PdfEx.Support.PdfBuilder.build()
      |> PdfEx.open()

    frags = Interpreter.interpret("{ 2 copy } BT 10 20 Td (A) Tj ET", doc, %{})
    assert [%{text: "A"}] = frags
  end
end
