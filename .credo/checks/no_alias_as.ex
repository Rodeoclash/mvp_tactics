defmodule Tactics.Credo.Check.NoAliasAs do
  @moduledoc false

  use Credo.Check,
    id: "TA1003",
    base_priority: :normal,
    category: :readability,
    explanations: [
      check: """
      Don't rename aliases. An `as:` rewrite forces the reader to hold a mapping between
      two names for the same module.

      Use the trailing segment that plain `alias` already gives you. When two modules in
      scope share a trailing segment, drop both aliases and write the full names, so
      `Tactics.Matches.Match` and `Tactics.Rooms.Match` rather than one alias and one rewrite.
      """
    ]

  @impl Credo.Check
  def run(source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    Credo.Code.prewalk(source_file, &traverse(&1, &2, issue_meta))
  end

  defp traverse({:alias, meta, [_module, opts]} = ast, issues, issue_meta) when is_list(opts) do
    case Keyword.fetch(opts, :as) do
      {:ok, {:__aliases__, _meta, segments}} ->
        {ast, [issue(issue_meta, meta, Enum.join(segments, ".")) | issues]}

      {:ok, _other} ->
        {ast, issues}

      :error ->
        {ast, issues}
    end
  end

  defp traverse(ast, issues, _issue_meta), do: {ast, issues}

  defp issue(issue_meta, meta, as_name) do
    format_issue(issue_meta,
      message: "Aliased as `#{as_name}`. Use the trailing segment, or the full module name.",
      line_no: meta[:line],
      column: meta[:column],
      trigger: as_name
    )
  end
end
