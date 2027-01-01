defmodule Tactics.MixProject do
  use Mix.Project

  def project do
    [
      app: :tactics,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      aliases: aliases(),
      deps: deps(),
      compilers: compilers(Mix.env()),
      listeners: [Phoenix.CodeReloader],
      dialyzer: [plt_local_path: "_build/plts", plt_core_path: "_build/plts"]
    ]
  end

  def application do
    [
      mod: {Tactics.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  # Boundary governs the layering of lib/. Test support reaches into internals on purpose,
  # so it is not checked there. The dev compile in `just check` enforces it.
  defp compilers(:test), do: [:phoenix_live_view] ++ Mix.compilers()
  defp compilers(_env), do: [:boundary, :phoenix_live_view] ++ Mix.compilers()

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:bandit, "== 1.16.0"},
      {:boundary, "== 0.12.1", runtime: false},
      {:ecto_sql, "== 3.15.0"},
      {:esbuild, "== 0.10.1", runtime: Mix.env() == :dev},
      {:jason, "== 1.4.5"},
      {:phoenix, "== 1.8.19"},
      {:phoenix_ecto, "== 4.7.1"},
      {:phoenix_html, "== 4.4.0"},
      {:phoenix_live_view, "== 1.2.18"},
      {:postgrex, "== 0.23.1"},
      {:benchee, "== 1.5.1", only: :dev, runtime: false},
      {:credo, "== 1.7.19", only: [:dev, :test], runtime: false},
      {:dialyxir, "== 1.4.9", only: [:dev, :test], runtime: false},
      {:excellent_migrations, "== 0.1.10", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "== 0.7.1", only: [:dev, :test], runtime: false},
      {:lazy_html, "== 0.1.17", only: :test},
      {:mix_audit, "== 2.1.5", only: [:dev, :test], runtime: false},
      {:oeditus_credo, "== 0.12.1", only: [:dev, :test], runtime: false},
      {:phoenix_live_reload, "== 1.7.0", only: :dev},
      {:sobelow, "== 0.20.0", only: [:dev, :test], runtime: false},
      {:styler, "== 1.12.2", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    [
      "ecto.setup": ["ecto.create", "ecto.migrate"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["esbuild.install --if-missing"],
      "assets.build": ["esbuild tactics"],
      "assets.deploy": ["esbuild tactics --minify", "phx.digest"]
    ]
  end
end
