defmodule PdfEx.Support.PdfBuilder do
  @moduledoc """
  Generates minimal, byte-perfect PDF binaries on-the-fly for use in tests.

  Constructs a real xref table with accurate byte offsets so the parser can
  be tested without relying on external fixture files.

  ## Usage

      pdf_bytes =
        PdfBuilder.new()
        |> PdfBuilder.add_object("<< /Type /Catalog /Pages 2 0 R >>")
        |> PdfBuilder.add_object("<< /Type /Pages /Count 0 /Kids [] >>")
        |> PdfBuilder.build()
  """

  defstruct version: "1.4", objects: [], next_id: 1, trailer_extra: ""

  @type t :: %__MODULE__{
          version: String.t(),
          objects: [{pos_integer(), String.t()}],
          next_id: pos_integer(),
          trailer_extra: String.t()
        }

  @doc "Extra trailer entries, e.g. ~s(/ID [<AABB> <CCDD>])."
  @spec with_trailer_extra(t(), String.t()) :: t()
  def with_trailer_extra(%__MODULE__{} = builder, extra) when is_binary(extra) do
    %__MODULE__{builder | trailer_extra: " " <> extra}
  end

  @spec new(String.t()) :: t()
  def new(version \\ "1.4"), do: %__MODULE__{version: version}

  @spec add_object(t(), String.t()) :: t()
  def add_object(%__MODULE__{} = builder, content) do
    id = builder.next_id

    %__MODULE__{
      builder
      | objects: builder.objects ++ [{id, content}],
        next_id: id + 1
    }
  end

  @spec add_stream_object(t(), binary()) :: t()
  def add_stream_object(%__MODULE__{} = builder, raw_content) when is_binary(raw_content) do
    length = byte_size(raw_content)
    content = "<< /Length #{length} >>\nstream\n#{raw_content}\nendstream"
    add_object(builder, content)
  end

  @spec build(t()) :: binary()
  def build(%__MODULE__{} = builder) do
    header = "%PDF-#{builder.version}\n%\xFF\xFF\xFF\xFF\n"

    {body, offsets} =
      Enum.reduce(builder.objects, {<<>>, %{}}, fn {id, data}, {bin, off_map} ->
        current_offset = byte_size(header) + byte_size(bin)
        obj_str = "#{id} 0 obj\n#{data}\nendobj\n"
        {bin <> obj_str, Map.put(off_map, id, current_offset)}
      end)

    xref_offset = byte_size(header) + byte_size(body)
    n = map_size(offsets) + 1

    # Each xref entry is exactly 20 bytes per spec:
    # 10-digit-offset SP 5-digit-gen SP type 2-byte-EOL
    # Using SP+LF as the 2-byte EOL gives exactly 20 bytes.
    xref_header = "xref\n0 #{n}\n0000000000 65535 f \n"

    xref_entries =
      1..(n - 1)
      |> Enum.map(fn id ->
        offset = Map.get(offsets, id, 0)
        "#{String.pad_leading("#{offset}", 10, "0")} 00000 n \n"
      end)
      |> Enum.join()

    trailer = """
    trailer
    << /Size #{n} /Root 1 0 R#{builder.trailer_extra} >>
    startxref
    #{xref_offset}
    %%EOF
    """

    header <> body <> xref_header <> xref_entries <> trailer
  end
end
