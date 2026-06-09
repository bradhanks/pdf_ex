defmodule PdfEx.CorpusTest do
  @moduledoc """
  Robustness sweep over real-world PDFs. Excluded by default (personal /
  third-party files are never committed); run with:

      PDF_EX_CORPUS_DIR=~/pdfs mix test --include corpus

  Default corpus dir: test/fixtures/corpus (gitignored).

  Invariants per file:
    1. open/1 returns a tagged tuple — NEVER raises (malformed/encrypted
       inputs may legitimately return {:error, _}).
    2. When open succeeds: page_count/1, pages/1, extract_text/1 return
       tagged tuples without raising.
    3. Unmutated round-trip is byte-identical (fix A).
    4. An incremental edit (new object appended) serializes and re-opens.
  """

  use ExUnit.Case, async: false
  alias PdfEx.{Resolver, Serializer}

  @moduletag :corpus
  @moduletag timeout: 300_000

  test "real-world PDFs: open/extract/round-trip invariants hold" do
    dir = System.get_env("PDF_EX_CORPUS_DIR", "test/fixtures/corpus") |> Path.expand()
    files = Path.wildcard(Path.join(dir, "*.pdf"))

    assert files != [], "no PDFs found in #{dir} — set PDF_EX_CORPUS_DIR"

    results = Enum.map(files, &check_file/1)

    opened = Enum.count(results, &(&1.opened == :ok))
    open_errors = Enum.count(results, &match?({:error, _}, &1.opened))
    failures = Enum.filter(results, &(&1.violations != []))

    IO.puts(
      "\ncorpus: #{length(files)} files — #{opened} opened, " <>
        "#{open_errors} open-errored (tolerated), #{length(failures)} invariant violations"
    )

    for f <- failures do
      IO.puts("  VIOLATION #{Path.basename(f.file)}:")
      for v <- f.violations, do: IO.puts("    - #{inspect(v)}")
    end

    assert failures == []
  end

  defp check_file(path) do
    bytes = File.read!(path)

    {opened, violations} =
      try do
        case PdfEx.open(bytes) do
          {:ok, doc} -> {:ok, read_invariants(doc, bytes) ++ edit_invariant(doc, bytes)}
          {:error, %PdfEx.Error{}} = err -> {err, []}
          other -> {:error, [{:open_returned_untagged, other}]}
        end
      rescue
        e -> {:raised, [{:open_raised, Exception.message(e)}]}
      end

    %{file: path, opened: opened, violations: violations}
  end

  defp read_invariants(doc, bytes) do
    checks = [
      {:page_count, fn -> PdfEx.page_count(doc) end},
      {:pages, fn -> PdfEx.pages(doc) end},
      {:extract_text, fn -> PdfEx.extract_text(doc) end}
    ]

    raised =
      Enum.flat_map(checks, fn {name, fun} ->
        try do
          case fun.() do
            {:ok, _} -> []
            {:error, _} -> []
            other -> [{name, :untagged_return, other}]
          end
        rescue
          e -> [{name, :raised, Exception.message(e)}]
        end
      end)

    roundtrip =
      try do
        if Serializer.serialize(doc, []) == bytes,
          do: [],
          else: [{:roundtrip, :not_byte_identical}]
      rescue
        e -> [{:roundtrip, :raised, Exception.message(e)}]
      end

    raised ++ roundtrip
  end

  defp edit_invariant(doc, bytes) do
    new_id = doc.trailer[:Size]

    if is_integer(new_id) and new_id > 0 do
      try do
        dirtied = %{doc | dirty_objects: %{{new_id, 0} => {:update, %{Type: :PdfExTest}}}}
        out = Serializer.serialize(dirtied, [])

        cond do
          binary_part(out, 0, byte_size(bytes)) != bytes ->
            [{:edit, :source_not_prefix}]

          true ->
            case PdfEx.open(out) do
              {:ok, reopened} ->
                case Resolver.resolve(reopened, {new_id, 0}) do
                  {:ok, %{Type: :PdfExTest}} -> []
                  other -> [{:edit, :appended_object_unresolvable, other}]
                end

              {:error, reason} ->
                [{:edit, :reopen_failed, reason}]
            end
        end
      rescue
        e -> [{:edit, :raised, Exception.message(e)}]
      end
    else
      [{:edit, :no_trailer_size}]
    end
  end
end
