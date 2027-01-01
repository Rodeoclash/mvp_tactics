[
  import_deps: [:ecto, :ecto_sql, :phoenix],
  subdirectories: ["priv/*/migrations"],
  plugins: [Phoenix.LiveView.HTMLFormatter, Styler],
  inputs: ["*.{heex,ex,exs}", ".credo.exs", ".credo/checks/*.ex", "{bench,config,lib,test}/**/*.{heex,ex,exs}"]
]
