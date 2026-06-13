defmodule PdfEx.COS.Parser do
  @moduledoc """
  Recursive-descent parser for COS objects.

  `parse/2` returns a single COS value; `parse_indirect_object/2` parses the full
  `N G obj ... endobj` wrapper and handles inline streams.

  A nesting depth counter threads through `do_parse`, `parse_dict`, and
  `parse_array` so pathologically nested documents (<<< ... >>> 10,000 deep)
  are rejected with `{:error, :max_nesting_depth}` before the stack blows.
  """

  alias PdfEx.COS.{Lexer, Name, Reference, Stream}

  # Errors are a bare atom or {atom, detail} — e.g. {:unexpected_token, tok}.
  @type error_reason :: atom() | tuple()
  @type parse_result :: {:ok, any(), non_neg_integer()} | {:error, error_reason()}

  # Generous limit: spec-conforming PDFs rarely exceed 5–10 levels; 512 stops
  # adversarial inputs while being invisible to real documents.
  @max_depth 512

  # ---------------------------------------------------------------------------
  # Public API
  # ---------------------------------------------------------------------------

  @spec parse(binary(), non_neg_integer()) :: parse_result()
  def parse(bin, offset), do: do_parse(bin, offset, 0)

  @doc """
  Parses an indirect object at `offset`: `N G obj <value> endobj`.
  If the value is a dictionary immediately followed by the `stream` keyword,
  the raw stream bytes are bundled into a `%PdfEx.COS.Stream{}`.

  Returns `{:ok, {obj_num, gen_num, value}, next_offset}`.
  """
  @spec parse_indirect_object(binary(), non_neg_integer()) ::
          {:ok, {non_neg_integer(), non_neg_integer(), any()}, non_neg_integer()}
          | {:error, error_reason()}
  def parse_indirect_object(bin, offset) do
    with {:ok, {:number, obj_num}, next1} when is_integer(obj_num) <-
           Lexer.tokenize_next(bin, offset),
         {:ok, {:number, gen_num}, next2} when is_integer(gen_num) <-
           Lexer.tokenize_next(bin, next1),
         {:ok, {:keyword, :obj}, next3} <- Lexer.tokenize_next(bin, next2),
         {:ok, value, next4} <- do_parse(bin, next3, 0) do
      case maybe_parse_stream(bin, next4, value) do
        {:ok, final_value, next5} -> {:ok, {obj_num, gen_num, final_value}, next5}
        :no_stream -> {:ok, {obj_num, gen_num, value}, next4}
      end
    else
      {:ok, _, _} -> {:error, :malformed_indirect_object}
      :eof -> {:error, :unexpected_eof}
      {:error, _} = err -> err
    end
  end

  # ---------------------------------------------------------------------------
  # Internal parsers — depth-guarded
  # ---------------------------------------------------------------------------

  defp do_parse(_bin, _offset, depth) when depth > @max_depth do
    {:error, :max_nesting_depth}
  end

  defp do_parse(bin, offset, depth) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, {:number, n}, next} when is_integer(n) ->
        try_indirect_ref(bin, next, n)

      {:ok, {:number, f}, next} ->
        {:ok, f, next}

      {:ok, {:boolean, b}, next} ->
        {:ok, b, next}

      {:ok, :null, next} ->
        {:ok, nil, next}

      {:ok, {:name, name}, next} ->
        {:ok, intern_name_value(name), next}

      {:ok, {:literal_string, s}, next} ->
        {:ok, s, next}

      {:ok, {:hex_string, s}, next} ->
        {:ok, s, next}

      {:ok, :dict_open, next} ->
        parse_dict(bin, next, [], depth + 1)

      {:ok, :array_open, next} ->
        parse_array(bin, next, [], depth + 1)

      :eof ->
        {:error, :unexpected_eof}

      {:error, reason} ->
        {:error, reason}

      other ->
        {:error, {:unexpected_token, other}}
    end
  end

  # Two-token lookahead to detect `N G R` indirect references.
  # `offset` is already past the first number; `n` is its value.
  defp try_indirect_ref(bin, offset, n) do
    with {:ok, {:number, gen}, next1} when is_integer(gen) and gen >= 0 <-
           Lexer.tokenize_next(bin, offset),
         {:ok, {:keyword, :R}, next2} <- Lexer.tokenize_next(bin, next1) do
      {:ok, %Reference{id: n, gen: gen}, next2}
    else
      _ -> {:ok, n, offset}
    end
  end

  defp parse_dict(_bin, _offset, _pairs, depth) when depth > @max_depth do
    {:error, :max_nesting_depth}
  end

  defp parse_dict(bin, offset, pairs, depth) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, :dict_close, next} ->
        {:ok, Map.new(pairs), next}

      {:ok, {:name, key}, next} ->
        case do_parse(bin, next, depth) do
          {:ok, value, next2} ->
            parse_dict(bin, next2, [{intern_dict_key(key), value} | pairs], depth)

          {:error, _} = err ->
            err
        end

      :eof ->
        {:error, :unterminated_dict}

      other ->
        {:error, {:unexpected_token_in_dict, other}}
    end
  end

  defp parse_array(_bin, _offset, _elements, depth) when depth > @max_depth do
    {:error, :max_nesting_depth}
  end

  defp parse_array(bin, offset, elements, depth) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, :array_close, next} ->
        {:ok, Enum.reverse(elements), next}

      :eof ->
        {:error, :unterminated_array}

      _ ->
        case do_parse(bin, offset, depth) do
          {:ok, value, next} -> parse_array(bin, next, [value | elements], depth)
          {:error, _} = err -> err
        end
    end
  end

  defp maybe_parse_stream(bin, offset, dict) when is_map(dict) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, {:keyword, :stream}, next} ->
        stream_data_start = skip_stream_newline(bin, next)
        length = direct_length(dict)

        if length > 0 and stream_data_start + length <= byte_size(bin) do
          # Copy the sub-binary so stream bytes don't pin the full source PDF
          # if the caller discards the document but retains the stream.
          raw = :binary.copy(binary_part(bin, stream_data_start, length))
          {:ok, %Stream{dictionary: dict, raw_bytes: raw}, stream_data_start + length}
        else
          case find_endstream(bin, stream_data_start) do
            {:ok, end_offset} ->
              raw =
                :binary.copy(binary_part(bin, stream_data_start, end_offset - stream_data_start))

              {:ok, %Stream{dictionary: dict, raw_bytes: raw}, end_offset}

            :not_found ->
              {:ok, %Stream{dictionary: dict, raw_bytes: <<>>}, stream_data_start}
          end
        end

      _ ->
        :no_stream
    end
  end

  defp maybe_parse_stream(_bin, _offset, _value), do: :no_stream

  defp skip_stream_newline(bin, offset) when offset >= byte_size(bin), do: offset

  defp skip_stream_newline(bin, offset) do
    <<char>> = binary_part(bin, offset, 1)

    case char do
      ?\r ->
        if offset + 1 < byte_size(bin) and binary_part(bin, offset + 1, 1) == <<?\n>>,
          do: offset + 2,
          else: offset + 1

      ?\n ->
        offset + 1

      _ ->
        offset
    end
  end

  defp direct_length(dict) do
    case Map.get(dict, :Length) do
      n when is_integer(n) and n >= 0 -> n
      _ -> 0
    end
  end

  defp find_endstream(bin, offset) do
    bin_size = byte_size(bin)
    needle = "endstream"
    needle_len = byte_size(needle)
    find_endstream_loop(bin, offset, bin_size, needle, needle_len)
  end

  defp find_endstream_loop(_bin, offset, bin_size, _needle, needle_len)
       when offset + needle_len > bin_size,
       do: :not_found

  defp find_endstream_loop(bin, offset, bin_size, needle, needle_len) do
    if binary_part(bin, offset, needle_len) == needle do
      actual_end =
        cond do
          offset >= 2 and binary_part(bin, offset - 2, 2) == "\r\n" -> offset - 2
          offset >= 1 and binary_part(bin, offset - 1, 1) == "\n" -> offset - 1
          true -> offset
        end

      {:ok, actual_end}
    else
      find_endstream_loop(bin, offset + 1, bin_size, needle, needle_len)
    end
  end

  # ---------------------------------------------------------------------------
  # Atom-safe name interning (CLAUDE.md §3)
  # ---------------------------------------------------------------------------
  # Interning requires the target atoms to be REGISTERED in the atom table,
  # not merely present in some .beam's literal pool: modules load lazily, so
  # a literal inside a not-yet-loaded module (e.g. PdfEx.Filter's :Filter)
  # does not exist when the first document is parsed. The canonical list
  # below lives in THIS module — loaded by definition before any intern call —
  # which makes the invariant structural instead of load-order luck.
  # (Found the hard way: the first parse in a fresh VM left /Filter as a
  # binary key, silently skipping xref-stream decompression.)
  # Hostile/unknown names never intern: values become %Name{}, keys stay binary.

  @known_names [
    # Document structure
    :Catalog,
    :Contents,
    :Count,
    :CropBox,
    :Encrypt,
    :ID,
    :Info,
    :Kids,
    :MediaBox,
    :ObjStm,
    :Page,
    :Pages,
    :Parent,
    :Prev,
    :Resources,
    :Root,
    :Rotate,
    :Size,
    :Type,
    # Streams and filters
    :Colors,
    :Columns,
    :DecodeParms,
    :DP,
    :F,
    :Filter,
    :First,
    :FlateDecode,
    :Index,
    :Length,
    :N,
    :Predictor,
    :W,
    :XRef,
    # Fonts and encodings
    :BaseEncoding,
    :CIDToGIDMap,
    :DescendantFonts,
    :Differences,
    :DW,
    :Encoding,
    :Font,
    :FontDescriptor,
    :FirstChar,
    :Identity,
    :"Identity-H",
    :MacRomanEncoding,
    :MissingWidth,
    :StandardEncoding,
    :Subtype,
    :ToUnicode,
    :Type0,
    :Widths,
    :WinAnsiEncoding
  ]

  @doc """
  Every PDF name the engine inspects as an atom, registered at module load.
  When new code looks up a new dict key or matches a new name value, add it
  here — a literal elsewhere only registers when its module happens to load.
  """
  @spec known_names() :: [atom()]
  def known_names, do: @known_names

  defp intern_name_value(name) do
    String.to_existing_atom(name)
  rescue
    ArgumentError -> %Name{value: name}
  end

  defp intern_dict_key(key) do
    String.to_existing_atom(key)
  rescue
    ArgumentError -> key
  end
end
