defmodule Tactics.Credo.Check.NoCatchAllOnTaggedTuple do
  @moduledoc false

  use Credo.Check,
    id: "TA1006",
    base_priority: :normal,
    category: :warning,
    param_defaults: [
      ignored_modules: ~w(
        Agent Application Base Code Date DateTime DynamicSupervisor Ecto Enum ExUnit File
        Float GenServer IO Integer Jason Kernel Keyword Logger Map MapSet Module
        NaiveDateTime Path Phoenix Plug Process Regex Registry String Supervisor System Task
        Time URI
      )
    ],
    explanations: [
      check: """
      A `_ ->` clause on a `case` over our own tagged tuples swallows error shapes.

      Exhaustive matching is the point. When a context grows a new `{:error, _}` variant,
      every site that must handle it should surface as a crash, not silently take the
      catch-all branch.

          # flagged
          case Matches.fetch(match_id) do
            {:ok, match} -> replay(match)
            _ -> :gone
          end

          # preferred
          case Matches.fetch(match_id) do
            {:ok, match} -> replay(match)
            {:error, :not_found} -> :gone
          end

      Only a `case` that already matches `{:ok, ...}` or `{:error, ...}` in one clause and
      also carries a bare `_ ->` is reported, so catch-alls over untagged subjects are
      left alone. Two further cases are skipped, neither of which the rule is aimed at:

        * calls into `:ignored_modules`, because a third party's error shapes are not
          ours to enumerate
        * a `case` whose clauses return only `true` or `false`, because the caller has
          already declared the outcome binary, and forcing exhaustiveness there turns a
          graceful `false` into a crash

      This does not govern catch-alls at process boundaries. A `handle_info/2` receiving a
      message it was never meant to handle is the opposite situation and still needs one.
      """,
      params: [
        ignored_modules: "Root module names whose return values are not ours to enumerate."
      ]
    ]

  alias Credo.Check.Params

  @impl Credo.Check
  def run(source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    ignored = Params.get(params, :ignored_modules, __MODULE__)

    Credo.Code.prewalk(source_file, &traverse(&1, &2, issue_meta, ignored))
  end

  defp traverse({:case, meta, [subject, body]} = ast, issues, issue_meta, ignored) do
    clauses = do_clauses(body)

    if reportable?(subject, clauses, ignored) do
      {ast, [issue(issue_meta, meta) | issues]}
    else
      {ast, issues}
    end
  end

  defp traverse(ast, issues, _issue_meta, _ignored), do: {ast, issues}

  defp reportable?(subject, clauses, ignored) do
    catch_all?(clauses) and tagged_tuple?(clauses) and
      not predicate?(clauses) and not ignored?(subject, ignored)
  end

  defp predicate?(clauses) do
    Enum.all?(clauses, fn
      {:->, _meta, [_pattern, body]} -> unwrap(body) in [true, false]
      _other -> false
    end)
  end

  defp do_clauses(body) when is_list(body) do
    Enum.find_value(body, [], fn
      {{:__block__, _meta, [:do]}, clauses} when is_list(clauses) -> clauses
      {:do, clauses} when is_list(clauses) -> clauses
      _other -> nil
    end)
  end

  defp do_clauses(_body), do: []

  defp catch_all?(clauses) do
    Enum.any?(clauses, fn
      {:->, _meta, [[{:_, _pattern_meta, context}], _body]} when is_atom(context) -> true
      _other -> false
    end)
  end

  defp tagged_tuple?(clauses) do
    Enum.any?(clauses, fn
      {:->, _meta, [[pattern], _body]} -> tagged?(pattern)
      _other -> false
    end)
  end

  defp tagged?({:when, _meta, [pattern, _guard]}), do: tagged?(pattern)
  defp tagged?({:{}, _meta, [tag | _rest]}), do: unwrap(tag) in [:ok, :error]
  defp tagged?({tag, _second}), do: unwrap(tag) in [:ok, :error]
  defp tagged?(_pattern), do: false

  defp unwrap({:__block__, _meta, [literal]}), do: literal
  defp unwrap(other), do: other

  defp ignored?({{:., _meta, [{:__aliases__, _alias_meta, [root | _rest]}, _fun]}, _call_meta, _args}, ignored) do
    to_string(root) in ignored
  end

  defp ignored?(_subject, _ignored), do: false

  defp issue(issue_meta, meta) do
    format_issue(issue_meta,
      message: "A `_ ->` clause here swallows error shapes. Match the tagged tuples explicitly.",
      line_no: meta[:line],
      column: meta[:column],
      trigger: "_"
    )
  end
end
