# Merged over Credo's default config: checks not listed here run with their defaults. Every
# deviation from them has its reason beside it. The whole tree has to pass: fix the code, or
# put a `credo:disable-for-next-line` with a reason on the line. Do not exclude files.
#
# Credo reads only .ex and .exs. The punctuation check in the justfile covers the rest.
%{
  configs: [
    %{
      name: "default",
      files: %{
        included: ["lib/", "test/"],
        excluded: [~r"/_build/", ~r"/deps/", ~r"/node_modules/"]
      },
      requires: [".credo/checks/"],
      strict: true,
      checks: [
        # Styler rewrites these as a `mix format` plugin, see .formatter.exs.
        # Leaving them enabled means Credo fighting the formatter.
        {Credo.Check.Consistency.MultiAliasImportRequireUse, false},
        {Credo.Check.Consistency.ParameterPatternMatching, false},
        {Credo.Check.Design.AliasUsage, false},
        {Credo.Check.Readability.AliasOrder, false},
        {Credo.Check.Readability.BlockPipe, false},
        {Credo.Check.Readability.LargeNumbers, false},
        {Credo.Check.Readability.ModuleDoc, false},
        {Credo.Check.Readability.MultiAlias, false},
        {Credo.Check.Readability.OneArityFunctionInPipe, false},
        {Credo.Check.Readability.ParenthesesOnZeroArityDefs, false},
        {Credo.Check.Readability.PipeIntoAnonymousFunctions, false},
        {Credo.Check.Readability.PreferImplicitTry, false},
        {Credo.Check.Readability.SinglePipe, false},
        {Credo.Check.Readability.StrictModuleLayout, false},
        {Credo.Check.Readability.StringSigils, false},
        {Credo.Check.Readability.UnnecessaryAliasExpansion, false},
        {Credo.Check.Readability.WithSingleClause, false},
        {Credo.Check.Refactor.CaseTrivialMatches, false},
        {Credo.Check.Refactor.CondStatements, false},
        {Credo.Check.Refactor.FilterCount, false},
        {Credo.Check.Refactor.MapInto, false},
        {Credo.Check.Refactor.MapJoin, false},
        {Credo.Check.Refactor.NegatedConditionsInUnless, false},
        {Credo.Check.Refactor.NegatedConditionsWithElse, false},
        {Credo.Check.Refactor.PipeChainStart, false},
        {Credo.Check.Refactor.RedundantWithClauseResult, false},
        {Credo.Check.Refactor.UnlessWithElse, false},
        {Credo.Check.Refactor.WithClauses, false},

        # Ours, from .credo/checks/, which `requires` above loads.
        {Tactics.Credo.Check.NoAliasAs, []},
        {Tactics.Credo.Check.NoCatchAllOnTaggedTuple, []},
        {Tactics.Credo.Check.NoUnicodeDashes, []},
        {Tactics.Credo.Check.NoUnicodeQuotes, []},
        {Tactics.Credo.Check.NoWithElse, []},

        # Third party, and run only if named here. These are the ones that SuperAPI picked.
        # Jump's catch a test that passes while it proves nothing.
        {Jump.CredoChecks.AssertElementSelectorCanNeverFail, []},
        {Jump.CredoChecks.TestHasNoAssertions, []},
        {Jump.CredoChecks.UnusedLiveViewAssign, []},
        {Jump.CredoChecks.VacuousTest, []},
        {Jump.CredoChecks.WeakAssertion, []},
        # Only for lib/, because Task.async and try/rescue are ordinary in tests.
        {OeditusCredo.Check.Warning.SwallowingException, files: %{excluded: [~r"/test/"]}},
        {OeditusCredo.Check.Warning.UnmanagedTask, files: %{excluded: [~r"/test/"]}}
      ]
    }
  ]
}
