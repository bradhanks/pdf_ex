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
      files: ~w(lib mix.exs README.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      extras: ["README.md", "LICENSE"]
    ]
  end
end
