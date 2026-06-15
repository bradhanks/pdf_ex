defmodule PdfEx.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/bradhanks/pdf_ex"

  def project do
    [
      app: :pdf_ex,
      version: @version,
      elixir: "~> 1.14",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description:
        "Pure-Elixir PDF parsing and lossless surgery engine: parse, extract text, " <>
          "edit pages, project to HTML, and serialize as byte-exact incremental updates.",
      package: package(),
      docs: docs()
    ]
  end

  def application do
    [extra_applications: [:logger, :telemetry], mod: {PdfEx.Application, []}]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:telemetry, "~> 1.3"},
      {:dialyxir, "~> 1.4", only: [:dev], runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false}
    ]
  end

  defp package do
    [
      licenses: ["MIT"],
      links: %{"GitHub" => @source_url},
      files: ~w(lib mix.exs README.md CHANGELOG.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      extras: ["README.md", "CHANGELOG.md", "LICENSE"],
      groups_for_modules: [
        "Core API": [PdfEx, PdfEx.Document, PdfEx.Error],
        Editing: [PdfEx.Editor, PdfEx.ContentEdit, PdfEx.Convert, PdfEx.Glyphs],
        "Collaboration (OTP)": [
          PdfEx.Session,
          PdfEx.Op,
          PdfEx.OT,
          PdfEx.DocumentSessionServer,
          PdfEx.CacheOwner
        ],
        Serialization: [
          PdfEx.Serializer,
          PdfEx.XRef.Builder,
          PdfEx.XRef.StreamBuilder,
          PdfEx.XRef.Bootstrap,
          PdfEx.XRef.Table,
          PdfEx.XRef.StreamParser,
          PdfEx.XRef.Walker
        ],
        "COS object model": [
          PdfEx.Resolver,
          PdfEx.ObjectStream,
          PdfEx.COS.Lexer,
          PdfEx.COS.Parser,
          PdfEx.COS.Serializer,
          PdfEx.COS.PdfString,
          PdfEx.COS.Name,
          PdfEx.COS.Reference,
          PdfEx.COS.Stream,
          PdfEx.COS.HexString,
          PdfEx.COS.LiteralString
        ],
        "Content streams": [PdfEx.Content.Interpreter, PdfEx.Content.Layout, PdfEx.Content.Tokens],
        Fonts: [
          PdfEx.Font.Metrics,
          PdfEx.Font.CIDMetrics,
          PdfEx.Font.Decoder,
          PdfEx.Font.Loader,
          PdfEx.Font.CMap,
          PdfEx.Font.TrueType,
          PdfEx.Font.Surgery,
          PdfEx.Model.Glyph
        ],
        Filters: [PdfEx.Filter, PdfEx.Filter.FlateDecode, PdfEx.Filter.Predictor],
        Internals: [PdfEx.Binary, PdfEx.PageTree]
      ]
    ]
  end
end
