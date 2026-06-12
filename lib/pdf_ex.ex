defmodule PdfEx do
  @moduledoc """
  Native Elixir PDF dissection and ingestion engine.

  Zero external dependencies. No NIFs. No C bindings.

  ## Usage

      iex> {:ok, doc} = PdfEx.open(File.read!("document.pdf"))
      iex> {:ok, pages} = PdfEx.pages(doc)
      iex> {:ok, text} = PdfEx.extract_text(doc)
  """

  alias PdfEx.{Document, Error}
  alias PdfEx.XRef.{Bootstrap, Walker}
  alias PdfEx.{PageTree, Resolver}
  alias PdfEx.COS.{Lexer, Reference, Stream}
  alias PdfEx.Content.{Interpreter, Layout}
  alias PdfEx.Filter.FlateDecode

  @spec open(binary()) :: {:ok, Document.t()} | {:error, Error.t()}
  def open(data) when is_binary(data) do
    with :ok <- verify_header(data),
         {:ok, startxref} <- Bootstrap.find_startxref(data),
         {:ok, xref_map, trailer} <- Walker.build_xref_map(data, startxref),
         :ok <- verify_unencrypted(trailer) do
      doc = %Document{
        source: data,
        revision_xref_offset: startxref,
        xref_style: detect_xref_style(data, startxref),
        xref_map: xref_map,
        trailer: trailer,
        object_cache: %{}
      }

      {:ok, doc}
    else
      {:error, reason} when is_atom(reason) ->
        {:error, Error.new(reason)}

      {:error, reason} ->
        {:error, Error.new(:parse_error, inspect(reason))}
    end
  end

  @spec open!(binary()) :: Document.t()
  def open!(data) do
    case open(data) do
      {:ok, doc} ->
        doc

      {:error, %Error{reason: reason, message: msg}} ->
        raise "PdfEx.open! failed: #{reason} — #{msg}"
    end
  end

  @spec page_count(Document.t()) :: {:ok, non_neg_integer()} | {:error, Error.t()}
  def page_count(%Document{} = doc) do
    root_ref = doc.trailer[:Root]

    with %Reference{id: id, gen: gen} <- root_ref,
         {:ok, catalog} <- Resolver.resolve(doc, {id, gen}),
         %Reference{id: pid, gen: pgen} <- catalog[:Pages],
         {:ok, pages} <- Resolver.resolve(doc, {pid, pgen}) do
      {:ok, pages[:Count] || 0}
    else
      _ -> {:error, Error.new(:cannot_determine_page_count)}
    end
  end

  @spec pages(Document.t()) :: {:ok, [PageTree.Page.t()]} | {:error, Error.t()}
  def pages(%Document{} = doc) do
    case PageTree.walk_pages(doc) do
      {:ok, page_list} -> {:ok, page_list}
      {:error, reason} when is_atom(reason) -> {:error, Error.new(reason)}
    end
  end

  @spec extract_text(Document.t()) :: {:ok, String.t()} | {:error, Error.t()}
  def extract_text(%Document{} = doc) do
    case pages(doc) do
      {:ok, page_list} ->
        text =
          page_list
          |> Enum.map(&extract_page_text(doc, &1))
          |> Enum.reject(&(&1 == ""))
          |> Enum.join("\n--- Page Break ---\n")

        {:ok, text}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec extract_text(Document.t(), pos_integer()) :: {:ok, String.t()} | {:error, Error.t()}
  def extract_text(%Document{} = doc, page_number)
      when is_integer(page_number) and page_number >= 1 do
    case pages(doc) do
      {:ok, page_list} ->
        case Enum.at(page_list, page_number - 1) do
          nil ->
            {:error, Error.new(:page_out_of_range, "page #{page_number} does not exist")}

          page ->
            {:ok, extract_page_text(doc, page)}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp extract_page_text(doc, page) do
    content_bytes =
      page.contents
      |> Enum.flat_map(fn
        %Reference{id: id, gen: gen} ->
          case Resolver.resolve(doc, {id, gen}) do
            {:ok, %Stream{dictionary: dict, raw_bytes: bytes}} ->
              [decompress_stream(bytes, dict)]

            _ ->
              []
          end

        _ ->
          []
      end)
      |> Enum.join("\n")

    fragments = Interpreter.interpret(content_bytes, doc, page.resources)
    Layout.reconstruct(fragments)
  end

  defp decompress_stream(bytes, dict) do
    filter = dict[:Filter] || dict[:F]

    case filter do
      :FlateDecode ->
        case FlateDecode.decode(bytes, dict[:DecodeParms] || dict[:DP]) do
          {:ok, data} -> data
          _ -> bytes
        end

      nil ->
        bytes

      _ ->
        bytes
    end
  end

  # Classic xref tables begin with the `xref` keyword; PDF 1.5+ xref streams
  # begin with an indirect-object header (a number). A number that does NOT
  # parse as an xref stream is a mispointed classic startxref (the Walker
  # recovers those), so the style is classic.
  defp detect_xref_style(data, startxref) do
    case Lexer.tokenize_next(data, startxref) do
      {:ok, {:keyword, :xref}, _} ->
        :classic

      {:ok, {:number, _}, _} ->
        case PdfEx.XRef.StreamParser.parse(data, startxref) do
          {:ok, _, _} -> :stream
          _ -> :classic
        end

      _ ->
        :classic
    end
  end

  defp verify_header(<<"%PDF-", _::binary>>), do: :ok
  defp verify_header(_), do: {:error, :not_a_pdf}

  # Encryption is unsupported: fail clearly at open rather than returning
  # garbage from every downstream string/stream read.
  # Walker guarantees a map trailer.
  defp verify_unencrypted(trailer) do
    if Map.has_key?(trailer, :Encrypt), do: {:error, :encrypted_pdf}, else: :ok
  end
end
