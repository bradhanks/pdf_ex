defmodule PdfEx.Content.Interpreter do
  @moduledoc """
  Stack-machine interpreter for PDF content streams.

  Executes text-rendering operators (BT/ET/Tf/Tm/Td/TD/T*/Tj/TJ/' and ")
  and emits TextFragment structs with position, size, and decoded text.

  Affine text matrix convention: {a, b, c, d, e, f} where (e, f) is translation.
  """

  alias PdfEx.COS.{Lexer, Reference}
  alias PdfEx.Font.{CMap, Decoder}
  alias PdfEx.Filter.FlateDecode
  alias PdfEx.Model.Glyph

  defmodule TextFragment do
    @moduledoc "A positioned, decoded text run from the content stream."
    @type t :: %__MODULE__{
            text: String.t(),
            x: float(),
            y: float(),
            width: float(),
            font_size: float()
          }
    defstruct [:text, :x, :y, :width, :font_size]
  end

  defstruct in_text: false,
            tm: {1, 0, 0, 1, 0, 0},
            tlm: {1, 0, 0, 1, 0, 0},
            t_f: nil,
            font_size: 12.0,
            char_spacing: 0.0,
            word_spacing: 0.0,
            leading: 0.0,
            operand_stack: [],
            decoders: %{},
            fragments: [],
            glyphs: [],
            show_op_index: 0

  @type t :: %__MODULE__{}

  @spec interpret(binary(), PdfEx.Document.t(), map()) :: [TextFragment.t()]
  def interpret(content_bytes, doc, resources) when is_binary(content_bytes) do
    state = %__MODULE__{}
    state = preload_fonts(state, resources, doc)

    case run_loop(content_bytes, 0, state) do
      {:ok, final_state} -> Enum.reverse(final_state.fragments)
      {:error, _} -> []
    end
  end

  @doc """
  Like `interpret/3` but also returns per-glyph records with show-op ordinals.
  Glyph `id` is nil here — UIDs are assigned by `PdfEx.Glyphs.index/1`.
  """
  @spec interpret_with_glyphs(binary(), PdfEx.Document.t(), map()) :: %{
          fragments: [TextFragment.t()],
          glyphs: [Glyph.t()]
        }
  def interpret_with_glyphs(content_bytes, doc, resources) when is_binary(content_bytes) do
    state = %__MODULE__{}
    state = preload_fonts(state, resources, doc)

    {:ok, final} = run_loop(content_bytes, 0, state)
    %{fragments: Enum.reverse(final.fragments), glyphs: Enum.reverse(final.glyphs)}
  end

  # ---------------------------------------------------------------------------
  # Font preloading
  # ---------------------------------------------------------------------------

  defp preload_fonts(state, resources, doc) do
    fonts = font_dict(resources, doc)

    decoders =
      Enum.reduce(fonts, %{}, fn {font_key, font_ref}, acc ->
        name = to_string(font_key)

        case load_font_decoder(font_ref, doc) do
          {:ok, decoder} -> Map.put(acc, name, decoder)
          _ -> acc
        end
      end)

    %{state | decoders: decoders}
  end

  # /Font (like /Resources) may itself be an indirect reference in real PDFs.
  defp font_dict(resources, doc) when is_map(resources) and not is_struct(resources) do
    case resources[:Font] do
      %Reference{id: id, gen: gen} ->
        case PdfEx.Resolver.resolve(doc, {id, gen}) do
          {:ok, m} when is_map(m) and not is_struct(m) -> m
          _ -> %{}
        end

      m when is_map(m) and not is_struct(m) ->
        m

      _ ->
        %{}
    end
  end

  defp font_dict(_, _), do: %{}

  defp load_font_decoder(%Reference{id: id, gen: gen}, doc) do
    case PdfEx.Resolver.resolve(doc, {id, gen}) do
      {:ok, font_dict} when is_map(font_dict) ->
        to_unicode = load_to_unicode(font_dict, doc)
        encoding = load_encoding(font_dict, doc)
        {:ok, Decoder.build_decoder(to_unicode, encoding)}

      _ ->
        {:error, :font_not_resolved}
    end
  end

  defp load_font_decoder(_, _), do: {:error, :not_a_reference}

  defp load_to_unicode(font_dict, doc) do
    case font_dict[:ToUnicode] do
      %Reference{id: id, gen: gen} ->
        case PdfEx.Resolver.resolve(doc, {id, gen}) do
          {:ok, %PdfEx.COS.Stream{dictionary: dict, raw_bytes: bytes}} ->
            decompressed = safe_decompress(bytes, dict)
            CMap.parse(decompressed)

          _ ->
            %{}
        end

      _ ->
        %{}
    end
  end

  defp load_encoding(font_dict, doc) do
    case font_dict[:Encoding] do
      %Reference{id: id, gen: gen} ->
        case PdfEx.Resolver.resolve(doc, {id, gen}) do
          {:ok, enc_dict} when is_map(enc_dict) -> enc_dict
          _ -> nil
        end

      enc_map when is_map(enc_map) ->
        enc_map

      _ ->
        nil
    end
  end

  defp safe_decompress(bytes, dict) do
    filter = dict[:Filter] || dict[:F]

    case filter do
      :FlateDecode ->
        case FlateDecode.decode(bytes, dict[:DecodeParms] || dict[:DP]) do
          {:ok, data} -> data
          _ -> bytes
        end

      _ ->
        bytes
    end
  end

  # ---------------------------------------------------------------------------
  # Main interpreter loop
  # ---------------------------------------------------------------------------

  defp run_loop(bin, offset, state) when offset >= byte_size(bin) do
    {:ok, state}
  end

  defp run_loop(bin, offset, state) do
    case Lexer.tokenize_next(bin, offset) do
      :eof ->
        {:ok, state}

      {:ok, :array_open, next} ->
        {array, after_array} = collect_array(bin, next, [])
        new_state = %{state | operand_stack: [array | state.operand_stack]}
        run_loop(bin, after_array, new_state)

      {:ok, :dict_open, next} ->
        after_dict = skip_dict(bin, next, 1)
        run_loop(bin, after_dict, state)

      {:ok, {:keyword, op}, next} ->
        new_state = execute_op(op, state)
        run_loop(bin, next, new_state)

      {:ok, token, next} ->
        new_state = %{state | operand_stack: [token | state.operand_stack]}
        run_loop(bin, next, new_state)

      {:error, _} ->
        if offset + 1 < byte_size(bin) do
          run_loop(bin, offset + 1, state)
        else
          {:ok, state}
        end
    end
  end

  defp collect_array(bin, offset, acc) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, :array_close, next} ->
        {Enum.reverse(acc), next}

      {:ok, :array_open, next} ->
        {nested, after_nested} = collect_array(bin, next, [])
        collect_array(bin, after_nested, [nested | acc])

      {:ok, token, next} ->
        collect_array(bin, next, [token | acc])

      :eof ->
        {Enum.reverse(acc), offset}

      {:error, _} ->
        if offset + 1 < byte_size(bin) do
          collect_array(bin, offset + 1, acc)
        else
          {Enum.reverse(acc), offset}
        end
    end
  end

  defp skip_dict(bin, offset, _depth) when offset >= byte_size(bin), do: offset
  defp skip_dict(_bin, offset, 0), do: offset

  defp skip_dict(bin, offset, depth) do
    case Lexer.tokenize_next(bin, offset) do
      {:ok, :dict_open, next} -> skip_dict(bin, next, depth + 1)
      {:ok, :dict_close, next} -> skip_dict(bin, next, depth - 1)
      {:ok, _, next} -> skip_dict(bin, next, depth)
      _ -> offset
    end
  end

  # ---------------------------------------------------------------------------
  # Operator dispatch
  # ---------------------------------------------------------------------------

  defp execute_op(:BT, state),
    do: %{
      state
      | in_text: true,
        tm: {1, 0, 0, 1, 0, 0},
        tlm: {1, 0, 0, 1, 0, 0},
        operand_stack: []
    }

  defp execute_op(:ET, state), do: %{state | in_text: false, operand_stack: []}

  # /F1 10 Tf: push name (/F1), push size (10) → stack = [size, name, ...]
  # Pop size first (top of stack), then pop name
  defp execute_op(:Tf, state) do
    case pop_number(state) do
      {:ok, size, state1} ->
        case pop_name(state1) do
          {:ok, name, state2} ->
            %{state2 | t_f: name, font_size: size / 1.0, operand_stack: []}

          _ ->
            %{state1 | font_size: size / 1.0, operand_stack: []}
        end

      _ ->
        %{state | operand_stack: []}
    end
  end

  # a b c d e f Tm: stack = [f, e, d, c, b, a] newest-first
  # pop_six_numbers builds [a, b, c, d, e, f] (last-popped-first = bottom-of-stack-first)
  defp execute_op(:Tm, state) do
    case pop_six_numbers(state) do
      {:ok, [a, b, c, d, e, f], state1} ->
        matrix = {a, b, c, d, e, f}
        %{state1 | tm: matrix, tlm: matrix, operand_stack: []}

      _ ->
        %{state | operand_stack: []}
    end
  end

  defp execute_op(:Td, state) do
    case pop_two_numbers(state) do
      {:ok, ty, tx, state1} ->
        new_tlm = translate_matrix(state1.tlm, tx, ty)
        %{state1 | tlm: new_tlm, tm: new_tlm, operand_stack: []}

      _ ->
        %{state | operand_stack: []}
    end
  end

  defp execute_op(:TD, state) do
    case pop_two_numbers(state) do
      {:ok, ty, tx, state1} ->
        new_state = %{state1 | leading: -ty}
        new_tlm = translate_matrix(new_state.tlm, tx, ty)
        %{new_state | tlm: new_tlm, tm: new_tlm, operand_stack: []}

      _ ->
        %{state | operand_stack: []}
    end
  end

  defp execute_op(:"T*", state) do
    new_tlm = translate_matrix(state.tlm, 0, -state.leading)
    %{state | tlm: new_tlm, tm: new_tlm, operand_stack: []}
  end

  defp execute_op(:Tj, state) do
    case pop_string(state) do
      {:ok, bytes, state1} ->
        emit_fragment(state1, bytes)

      _ ->
        %{state | operand_stack: []}
    end
  end

  defp execute_op(:TJ, state) do
    case pop_array(state) do
      {:ok, array, state1} ->
        render_tj(state1, array)

      _ ->
        %{state | operand_stack: []}
    end
  end

  # `'` operator: move to next line, then show string
  defp execute_op(:"'", state) do
    new_tlm = translate_matrix(state.tlm, 0, -state.leading)
    state1 = %{state | tlm: new_tlm, tm: new_tlm}

    case pop_string(state1) do
      {:ok, bytes, state2} -> emit_fragment(state2, bytes)
      _ -> %{state1 | operand_stack: []}
    end
  end

  # `"` operator: set word/char spacing, move to next line, show string
  defp execute_op(:"\"", state) do
    {state1, _aw, _ac} =
      case {pop_number(state), state} do
        {{:ok, ac, s1}, _} ->
          case pop_number(s1) do
            {:ok, aw, s2} -> {s2, aw, ac}
            _ -> {s1, 0.0, 0.0}
          end

        _ ->
          {state, 0.0, 0.0}
      end

    new_tlm = translate_matrix(state1.tlm, 0, -state1.leading)
    state2 = %{state1 | tlm: new_tlm, tm: new_tlm}

    case pop_string(state2) do
      {:ok, bytes, state3} -> emit_fragment(state3, bytes)
      _ -> %{state2 | operand_stack: []}
    end
  end

  # Graphics state operators that manipulate the stack — clear and move on
  defp execute_op(:cm, state), do: %{state | operand_stack: []}
  defp execute_op(:q, state), do: %{state | operand_stack: []}
  defp execute_op(:Q, state), do: %{state | operand_stack: []}
  defp execute_op(:w, state), do: %{state | operand_stack: []}
  defp execute_op(:J, state), do: %{state | operand_stack: []}
  defp execute_op(:j, state), do: %{state | operand_stack: []}
  defp execute_op(:M, state), do: %{state | operand_stack: []}
  defp execute_op(:d, state), do: %{state | operand_stack: []}
  defp execute_op(:ri, state), do: %{state | operand_stack: []}
  defp execute_op(:i, state), do: %{state | operand_stack: []}
  defp execute_op(:gs, state), do: %{state | operand_stack: []}
  defp execute_op(:sc, state), do: %{state | operand_stack: []}
  defp execute_op(:SC, state), do: %{state | operand_stack: []}
  defp execute_op(:scn, state), do: %{state | operand_stack: []}
  defp execute_op(:SCN, state), do: %{state | operand_stack: []}
  defp execute_op(:rg, state), do: %{state | operand_stack: []}
  defp execute_op(:RG, state), do: %{state | operand_stack: []}
  defp execute_op(:g, state), do: %{state | operand_stack: []}
  defp execute_op(:G, state), do: %{state | operand_stack: []}
  defp execute_op(:k, state), do: %{state | operand_stack: []}
  defp execute_op(:K, state), do: %{state | operand_stack: []}
  defp execute_op(:cs, state), do: %{state | operand_stack: []}
  defp execute_op(:CS, state), do: %{state | operand_stack: []}
  defp execute_op(:sh, state), do: %{state | operand_stack: []}
  defp execute_op(:m, state), do: %{state | operand_stack: []}
  defp execute_op(:l, state), do: %{state | operand_stack: []}
  defp execute_op(:c, state), do: %{state | operand_stack: []}
  defp execute_op(:v, state), do: %{state | operand_stack: []}
  defp execute_op(:y, state), do: %{state | operand_stack: []}
  defp execute_op(:h, state), do: %{state | operand_stack: []}
  defp execute_op(:re, state), do: %{state | operand_stack: []}
  defp execute_op(:S, state), do: %{state | operand_stack: []}
  defp execute_op(:s, state), do: %{state | operand_stack: []}
  defp execute_op(:f, state), do: %{state | operand_stack: []}
  defp execute_op(:F, state), do: %{state | operand_stack: []}
  defp execute_op(:"f*", state), do: %{state | operand_stack: []}
  defp execute_op(:B, state), do: %{state | operand_stack: []}
  defp execute_op(:"B*", state), do: %{state | operand_stack: []}
  defp execute_op(:b, state), do: %{state | operand_stack: []}
  defp execute_op(:"b*", state), do: %{state | operand_stack: []}
  defp execute_op(:n, state), do: %{state | operand_stack: []}
  defp execute_op(:W, state), do: %{state | operand_stack: []}
  defp execute_op(:"W*", state), do: %{state | operand_stack: []}
  defp execute_op(:Do, state), do: %{state | operand_stack: []}

  defp execute_op(:Tc, state) do
    case pop_number(state) do
      {:ok, tc, state1} -> %{state1 | char_spacing: tc / 1.0, operand_stack: []}
      _ -> %{state | operand_stack: []}
    end
  end

  defp execute_op(:Tw, state) do
    case pop_number(state) do
      {:ok, tw, state1} -> %{state1 | word_spacing: tw / 1.0, operand_stack: []}
      _ -> %{state | operand_stack: []}
    end
  end

  defp execute_op(:TL, state) do
    case pop_number(state) do
      {:ok, tl, state1} -> %{state1 | leading: tl / 1.0, operand_stack: []}
      _ -> %{state | operand_stack: []}
    end
  end

  defp execute_op(:Ts, state), do: %{state | operand_stack: []}
  defp execute_op(:Tz, state), do: %{state | operand_stack: []}
  defp execute_op(:Tr, state), do: %{state | operand_stack: []}
  # Unknown operator: clear stack
  defp execute_op(_op, state), do: %{state | operand_stack: []}

  # ---------------------------------------------------------------------------
  # Stack helpers
  # ---------------------------------------------------------------------------

  defp pop_number(%{operand_stack: [{:number, n} | rest]} = state),
    do: {:ok, n / 1.0, %{state | operand_stack: rest}}

  defp pop_number(state), do: {:error, :not_a_number, state}

  defp pop_name(%{operand_stack: [{:name, n} | rest]} = state),
    do: {:ok, n, %{state | operand_stack: rest}}

  defp pop_name(%{operand_stack: [{:keyword, kw} | rest]} = state),
    do: {:ok, to_string(kw), %{state | operand_stack: rest}}

  defp pop_name(state), do: {:error, :not_a_name, state}

  defp pop_string(%{operand_stack: [{:literal_string, s} | rest]} = state),
    do: {:ok, s, %{state | operand_stack: rest}}

  defp pop_string(%{operand_stack: [{:hex_string, s} | rest]} = state),
    do: {:ok, s, %{state | operand_stack: rest}}

  defp pop_string(state), do: {:error, :not_a_string, state}

  defp pop_array(%{operand_stack: [arr | rest]} = state) when is_list(arr),
    do: {:ok, arr, %{state | operand_stack: rest}}

  defp pop_array(state), do: {:error, :not_an_array, state}

  defp pop_two_numbers(state) do
    case pop_number(state) do
      {:ok, second, state1} ->
        case pop_number(state1) do
          {:ok, first, state2} -> {:ok, second, first, state2}
          err -> err
        end

      err ->
        err
    end
  end

  defp pop_six_numbers(state) do
    Enum.reduce(1..6, {:ok, [], state}, fn
      _, {:ok, acc, s} ->
        case pop_number(s) do
          {:ok, n, s1} -> {:ok, [n | acc], s1}
          _ -> {:error, :not_enough_numbers}
        end

      _, err ->
        err
    end)
  end

  # ---------------------------------------------------------------------------
  # Text rendering
  # ---------------------------------------------------------------------------

  defp emit_fragment(state, bytes) do
    text = decode_string(bytes, state.t_f, state)
    {_a, _b, _c, _d, x, y} = state.tm
    font_size = state.font_size
    char_count = String.length(text)
    char_width = font_size * 0.6
    width = char_count * char_width

    frag = %TextFragment{text: text, x: x, y: y, width: width, font_size: font_size}

    index_offset = glyph_index_offset(state)

    glyphs =
      text
      |> String.graphemes()
      |> Enum.with_index()
      |> Enum.map(fn {ch, i} ->
        %Glyph{
          char: ch,
          char_code: char_code_of(ch),
          font_ref: state.t_f,
          font_size: font_size,
          x: x + i * char_width,
          y: y,
          show_op_index: state.show_op_index,
          glyph_index: index_offset + i
        }
      end)

    new_tm = advance_text_matrix(state.tm, width)

    %{
      state
      | tm: new_tm,
        fragments: [frag | state.fragments],
        glyphs: Enum.reverse(glyphs) ++ state.glyphs,
        show_op_index: state.show_op_index + 1,
        operand_stack: []
    }
  end

  # Decoded text may contain raw non-UTF8 bytes (fonts without ToUnicode);
  # fall back to the first byte rather than raising.
  defp char_code_of(<<cp::utf8, _::binary>>), do: cp
  defp char_code_of(<<b, _::binary>>), do: b
  defp char_code_of(_), do: 0

  # Continue glyph numbering across multiple strings of one TJ op.
  defp glyph_index_offset(state) do
    case state.glyphs do
      [%Glyph{show_op_index: prev_op, glyph_index: prev_idx} | _] ->
        if prev_op == state.show_op_index, do: prev_idx + 1, else: 0

      _ ->
        0
    end
  end

  defp render_tj(state, array) do
    op_index = state.show_op_index

    final_state =
      Enum.reduce(array, state, fn
        {:literal_string, bytes}, s ->
          # Pin the ordinal: every string in this TJ belongs to the same show op.
          s2 = emit_fragment(%{s | show_op_index: op_index}, bytes)
          %{s2 | show_op_index: op_index}

        {:hex_string, bytes}, s ->
          s2 = emit_fragment(%{s | show_op_index: op_index}, bytes)
          %{s2 | show_op_index: op_index}

        {:number, kern}, s ->
          # Kerning adjustments (negative = move right in text space units / 1000)
          {a, b, c, d, e, f} = s.tm
          adjust = -kern / 1000.0 * s.font_size
          %{s | tm: {a, b, c, d, e + adjust, f}}

        _, s ->
          s
      end)

    %{final_state | show_op_index: op_index + 1, operand_stack: []}
  end

  defp decode_string(bytes, nil, _state), do: bytes

  defp decode_string(bytes, font_name, state) do
    decoder = Map.get(state.decoders, font_name)
    Decoder.decode(bytes, decoder)
  end

  # ---------------------------------------------------------------------------
  # Matrix math
  # ---------------------------------------------------------------------------

  # Translate the text line matrix by (tx, ty) in text space
  defp translate_matrix({a, b, c, d, e, f}, tx, ty) do
    {a, b, c, d, e + tx * a + ty * c, f + tx * b + ty * d}
  end

  # Advance the text matrix by `width` along the current x direction
  defp advance_text_matrix({a, b, c, d, e, f}, width) do
    {a, b, c, d, e + width * a, f + width * b}
  end
end
