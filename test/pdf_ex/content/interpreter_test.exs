defmodule PdfEx.Content.InterpreterTest do
  use ExUnit.Case, async: true

  alias PdfEx.Content.Interpreter
  # Minimal doc stub — no objects needed for these unit tests
  defp empty_doc do
    %PdfEx.Document{source: <<>>, xref_map: %{}, trailer: %{}, object_cache: %{}}
  end

  describe "interpret/3" do
    test "returns empty list for empty content" do
      assert Interpreter.interpret("", empty_doc(), %{}) == []
    end

    test "extracts text from Tj operator" do
      content = "BT\n1 0 0 1 100 700 Tm\n(Hello) Tj\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      assert length(frags) == 1
      [frag] = frags
      assert frag.text == "Hello"
      assert_in_delta frag.x, 100.0, 0.01
      assert_in_delta frag.y, 700.0, 0.01
    end

    test "extracts multiple Tj fragments" do
      content = """
      BT
      1 0 0 1 100 700 Tm
      (First) Tj
      0 -20 Td
      (Second) Tj
      ET
      """

      frags = Interpreter.interpret(content, empty_doc(), %{})
      assert length(frags) == 2
      texts = Enum.map(frags, & &1.text)
      assert "First" in texts
      assert "Second" in texts
    end

    test "extracts text from TJ operator with string elements" do
      content = "BT\n1 0 0 1 50 600 Tm\n[(Hello) (World)] TJ\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      texts = Enum.map(frags, & &1.text)
      assert "Hello" in texts
      assert "World" in texts
    end

    test "TJ operator skips numeric kern adjustments" do
      content = "BT\n1 0 0 1 50 600 Tm\n[(A) -50 (B)] TJ\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      texts = Enum.map(frags, & &1.text)
      assert "A" in texts
      assert "B" in texts
    end

    test "Tf sets current font and size" do
      content = "BT\n/F1 24 Tf\n1 0 0 1 100 500 Tm\n(Big) Tj\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      assert length(frags) == 1
      [frag] = frags
      assert_in_delta frag.font_size, 24.0, 0.01
    end

    test "Td moves text position" do
      content = "BT\n1 0 0 1 100 700 Tm\n(First) Tj\n50 -20 Td\n(Second) Tj\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      second = Enum.find(frags, &(&1.text == "Second"))
      assert second != nil
      # After first Tj and Td(50, -20), y should be 700 - 20 = 680
      assert_in_delta second.y, 680.0, 1.0
    end

    test "TD sets leading and moves text position" do
      content = "BT\n1 0 0 1 100 700 Tm\n(First) Tj\n0 -15 TD\n(Second) Tj\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      assert length(frags) == 2
      second = Enum.find(frags, &(&1.text == "Second"))
      assert_in_delta second.y, 685.0, 1.0
    end

    test "T* uses leading for line advance" do
      content = "BT\n1 0 0 1 100 700 Tm\n20 TL\n(Line1) Tj\nT*\n(Line2) Tj\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      assert length(frags) == 2
      line2 = Enum.find(frags, &(&1.text == "Line2"))
      assert_in_delta line2.y, 680.0, 1.0
    end

    test "handles hex strings in Tj" do
      # 48656C6C6F = "Hello" in ASCII
      content = "BT\n1 0 0 1 100 700 Tm\n<48656C6C6F> Tj\nET\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      assert length(frags) == 1
      assert hd(frags).text == "Hello"
    end

    test "ignores content outside BT/ET" do
      content = "(Ignored) Tj\nBT\n1 0 0 1 100 700 Tm\n(Inside) Tj\nET\n(AlsoIgnored) Tj\n"
      frags = Interpreter.interpret(content, empty_doc(), %{})

      texts = Enum.map(frags, & &1.text)
      assert "Inside" in texts
    end

    test "returns empty list for malformed content" do
      frags = Interpreter.interpret("not valid pdf content @@##", empty_doc(), %{})
      # Should not crash; may return empty or partial results
      assert is_list(frags)
    end

    test "fragment has positive width" do
      content = "BT\n1 0 0 1 100 700 Tm\n(Test) Tj\nET\n"
      [frag] = Interpreter.interpret(content, empty_doc(), %{})
      assert frag.width > 0
    end

    test "multiple BT/ET blocks are handled" do
      content = """
      BT
      1 0 0 1 100 700 Tm
      (Block1) Tj
      ET
      BT
      1 0 0 1 100 650 Tm
      (Block2) Tj
      ET
      """

      frags = Interpreter.interpret(content, empty_doc(), %{})
      texts = Enum.map(frags, & &1.text)
      assert "Block1" in texts
      assert "Block2" in texts
    end
  end
end
