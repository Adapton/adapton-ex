defmodule Adapton.MixProject do
  use Mix.Project

  def project do
    [
      app: :adapton,
      version: "0.2.0",
      elixir: "~> 1.18",
      description: "Named, demand-driven incremental computation for Elixir",
      package: [
        licenses: ["Apache-2.0"],
        links: %{"GitHub" => "https://github.com/Adapton/adapton-ex"},
        files: ~w(lib mix.exs LICENSE README.md CHANGELOG.md bench/*.svg)
      ],
      deps: []
    ]
  end
end
