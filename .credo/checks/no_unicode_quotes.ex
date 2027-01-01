defmodule Tactics.Credo.Check.NoUnicodeQuotes do
  @moduledoc false

  use Credo.Check,
    id: "TA1002",
    base_priority: :normal,
    category: :readability,
    explanations: [
      check: """
      Curly quotes and the ellipsis character are not ASCII. Use `'`, `"` and `...`.

      In strings an external consumer can see (API responses, webhook payloads, partner
      copy) plain ASCII is a hard requirement rather than a preference. Elsewhere it
      keeps source greppable, since a curly apostrophe does not match a search for a
      straight one.

      Replacing a curly double quote inside a double-quoted string needs an escape or a
      different sigil. Read the line before substituting.
      """
    ]

  @quotes %{
    "‘" => {"a left single quote", "'"},
    "’" => {"a right single quote", "'"},
    "“" => {"a left double quote", "\""},
    "”" => {"a right double quote", "\""},
    "…" => {"an ellipsis", "..."}
  }

  @impl Credo.Check
  def run(source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    source_file
    |> SourceFile.lines()
    |> Enum.flat_map(fn {line_no, line} ->
      Enum.flat_map(@quotes, fn {char, {name, replacement}} ->
        line
        |> columns_of(char)
        |> Enum.map(&issue(issue_meta, line_no, &1, char, name, replacement))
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

  defp issue(issue_meta, line_no, column, char, name, replacement) do
    format_issue(issue_meta,
      message: "Found #{name}. Use #{replacement} instead.",
      line_no: line_no,
      column: column,
      trigger: char
    )
  end
end
