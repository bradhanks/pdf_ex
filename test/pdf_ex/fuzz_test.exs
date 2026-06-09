defmodule PdfEx.FuzzTest do
  @moduledoc """
  Deterministic adversarial-input sweep (seeded — failures are reproducible).

  Invariants under ANY input: `open/1` returns a tagged tuple without raising
  or hanging; when it succeeds, `extract_text/1` and `pages/1` do too, and the
  unmutated round-trip stays byte-identical.
  """

  use ExUnit.Case, async: true
  alias PdfEx.Support.PdfFixtures
  alias PdfEx.Serializer

  @seed {1_234, 5_678, 9_012}
  @mutations_per_fixture 150

  defp fixtures do
    [
      {"flat_three_page", PdfFixtures.flat_three_page()},
      {"glyph_page", PdfFixtures.glyph_page()},
      {"xref_stream_pdf", PdfFixtures.xref_stream_pdf()}
    ]
  end

  # Each input runs in its own task with a hard per-input deadline, so a
  # hang surfaces as a NAMED failure instead of a silent suite timeout.
  # The task function never raises across the link — it returns :ok | {:fail, msg}.
  defp assert_invariants(bytes, label) do
    task = Task.async(fn -> check(bytes, label) end)

    case Task.yield(task, 3_000) || Task.shutdown(task, :brutal_kill) do
      {:ok, :ok} -> :ok
      {:ok, {:fail, msg}} -> flunk(msg)
      {:exit, reason} -> flunk("#{label}: crashed — #{inspect(reason)}")
      nil -> flunk("#{label}: HANG (no result within 3s)")
    end
  end

  defp check(bytes, label) do
    case PdfEx.open(bytes) do
      {:ok, doc} ->
        with :ok <- tagged(PdfEx.extract_text(doc), label, :extract_text),
             :ok <- tagged(PdfEx.pages(doc), label, :pages) do
          if Serializer.serialize(doc, []) == bytes,
            do: :ok,
            else: {:fail, "#{label}: unmutated round-trip not byte-identical"}
        end

      {:error, %PdfEx.Error{}} ->
        :ok

      other ->
        {:fail, "#{label}: open returned untagged #{inspect(other)}"}
    end
  rescue
    e -> {:fail, "#{label}: raised #{Exception.message(e)}"}
  catch
    kind, value -> {:fail, "#{label}: #{kind} #{inspect(value)}"}
  end

  defp tagged({:ok, _}, _label, _name), do: :ok
  defp tagged({:error, _}, _label, _name), do: :ok
  defp tagged(other, label, name), do: {:fail, "#{label}: #{name} untagged #{inspect(other)}"}

  @tag timeout: 120_000
  test "truncation at every 1/64th never raises or hangs" do
    for {name, bytes} <- fixtures(), step <- 0..63 do
      len = div(byte_size(bytes) * step, 64)
      assert_invariants(binary_part(bytes, 0, len), "#{name} truncated@#{len}")
    end
  end

  @tag timeout: 120_000
  test "random single/multi byte mutations never raise or hang" do
    :rand.seed(:exsss, @seed)

    for {name, bytes} <- fixtures(), i <- 1..@mutations_per_fixture do
      size = byte_size(bytes)
      flips = :rand.uniform(4)

      mutated =
        Enum.reduce(1..flips, bytes, fn _, acc ->
          pos = :rand.uniform(size) - 1
          <<pre::binary-size(pos), _old, post::binary>> = acc
          <<pre::binary, :rand.uniform(256) - 1, post::binary>>
        end)

      assert_invariants(mutated, "#{name} mutation##{i}")
    end
  end

  @tag timeout: 60_000
  test "pathological inputs: empty, header-only, junk, deep nesting" do
    inputs = [
      {"empty", ""},
      {"header_only", "%PDF-1.4"},
      {"junk", :binary.copy(<<0xDE, 0xAD>>, 50_000)},
      {"nesting_bomb",
       "%PDF-1.4\n1 0 obj\n" <>
         :binary.copy("<<", 5_000) <>
         "\nendobj\ntrailer\n<< /Size 1 >>\nstartxref\n9\n%%EOF"},
      {"startxref_loop",
       "%PDF-1.4\nxref\n0 1\n0000000000 65535 f \ntrailer\n<< /Prev 9 >>\nstartxref\n9\n%%EOF"}
    ]

    for {label, bytes} <- inputs, do: assert_invariants(bytes, label)
  end
end
