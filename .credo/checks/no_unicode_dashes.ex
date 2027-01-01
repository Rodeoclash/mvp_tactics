defmodule Tactics.Credo.Check.NoUnicodeDashes do
  @moduledoc false

  use Credo.Check,
    id: "TA1001",
    base_priority: :normal,
    category: :readability,
    explanations: [
      check: """
      Em and en dashes are not punctuation here. Use a full stop.

      A dash reads as a pause between clauses, and almost every one is a full stop in
      disguise, so split the sentence instead. The ASCII substitutes are no better: a
      bare `-` or `--` standing in as a pause is the same problem written differently.
      In strings an external consumer can see (API responses, webhook payloads, partner
      copy) plain ASCII is a hard requirement rather than a preference.

      Not every dash wants a full stop. A label followed by a description takes a colon,
      a parenthetical takes commas or brackets, and a list intro takes a colon. Pick the
      mark that fits rather than substituting mechanically.

      Hyphens are untouched. They stay correct in compound words (`user-facing`), CLI
      flags, ranges and identifiers. This check is about dashes used as punctuation
      between clauses.
      """
    ]

  @dashes %{"—" => "an em dash", "–" => "an en dash"}

  @impl Credo.Check
  def run(source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    source_file
    |> SourceFile.lines()
    |> Enum.flat_map(fn {line_no, line} ->
      Enum.flat_map(@dashes, fn {char, name} ->
        line
        |> columns_of(char)
        |> Enum.map(&issue(issue_meta, line_no, &1, char, name))
      end)
    end)
  end

  defp columns_of(line, char) do
    line
    |> String.graphemes()
    |> Enum.with_index(1)
    |> Enum.filter(fn {grapheme, _column} -> grapheme == char end)
    |> Enum.map(fn {_grapheme, column} -> column end)
  end

  defp issue(issue_meta, line_no, column, char, name) do
    format_issue(issue_meta,
      message: "Found #{name}. Use a full stop, or the mark that fits (colon, comma, brackets).",
      line_no: line_no,
      column: column,
      trigger: char
    )
  end
end
