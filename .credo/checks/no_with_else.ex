defmodule Tactics.Credo.Check.NoWithElse do
  @moduledoc false

  use Credo.Check,
    id: "TA1005",
    base_priority: :normal,
    category: :refactor,
    explanations: [
      check: """
      An `else` on a `with` conflates errors from different steps.

      Every clause in the chain funnels into one `else`, so a reader cannot tell which
      step produced which error, and adding a failure mode to one step means checking
      every `else` clause to see whether it is already handled.

          # flagged
          with {:ok, request} <- build_request(id),
               {:ok, response} <- deliver(request) do
            handle(response)
          else
            {:error, :not_found} -> {:cancel, :employee_not_found}
            {:error, :no_connection} -> {:cancel, :no_active_connection}
          end

          # preferred, each error sits next to the call that returns it
          case build_request(id) do
            {:ok, request} -> deliver_and_handle(request)
            {:error, :not_found} -> {:cancel, :employee_not_found}
          end

          defp deliver_and_handle(request) do
            case deliver(request) do
              {:ok, response} -> handle(response)
              {:error, :no_connection} -> {:cancel, :no_active_connection}
            end
          end

      A `with` with no `else` is fine and is not reported. That form returns the
      unmatched value verbatim, which is unambiguous. For longer chains prefer a helper
      function per step over nesting `case` more than two deep.
      """
    ]

  @impl Credo.Check
  def run(source_file, params) do
    issue_meta = IssueMeta.for(source_file, params)

    Credo.Code.prewalk(source_file, &traverse(&1, &2, issue_meta))
  end

  defp traverse({:with, meta, args} = ast, issues, issue_meta) when is_list(args) do
    if args |> List.last() |> else_block?() do
      {ast, [issue(issue_meta, meta) | issues]}
    else
      {ast, issues}
    end
  end

  defp traverse(ast, issues, _issue_meta), do: {ast, issues}

  # The key arrives bare or wrapped in a block node depending on whether the source was
  # parsed with a literal encoder.
  defp else_block?(body) when is_list(body) do
    Enum.any?(body, fn
      {{:__block__, _meta, [:else]}, _clauses} -> true
      {:else, _clauses} -> true
      _other -> false
    end)
  end

  defp else_block?(_body), do: false

  defp issue(issue_meta, meta) do
    format_issue(issue_meta,
      message: "A `with` with an `else` conflates errors from different steps. Use `case` per step.",
      line_no: meta[:line],
      column: meta[:column],
      trigger: "with"
    )
  end
end
