defmodule PdfEx.Filter.Codec do
  @moduledoc """
  Behaviour for a stream filter codec (e.g. Flate, LZW, ASCII85).

  `PdfEx.Filter` dispatches a stream's `/Filter` chain to the codec registered
  for each filter name. Built-in codecs are listed in `PdfEx.Filter`; additional
  codecs are registered without editing the dispatcher:

      config :pdf_ex, filter_codecs: [MyApp.LZWDecode]

  A codec declares the `/Filter` names it handles via `names/0` and decodes one
  link of the chain via `decode/2`. `decode/2` receives the already-normalized
  `/DecodeParms` for this filter (`nil` when absent or indirect) and must never
  raise on malformed input — return `{:error, reason}` instead.
  """

  @doc "The `/Filter` name atoms this codec handles (e.g. `[:FlateDecode]`)."
  @callback names() :: [atom()]

  @doc "Decodes one filter link. Returns `{:ok, bytes}` or `{:error, reason}`; never raises."
  @callback decode(binary(), map() | nil) :: {:ok, binary()} | {:error, term()}
end
