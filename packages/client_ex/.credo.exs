# Credo configuration. Run with `mix credo --strict`, as CI does.
#
# The same checks as apps/bot/.credo.exs, on the hand-written code only: the
# code in lib/generated is written by oapi_generator and never edited by hand,
# so an issue there could not be fixed. Keep the checks in step with the bot's.
%{
  configs: [
    %{
      name: "default",
      files: %{
        included: [
          "lib/",
          "generator/",
          "test/",
          "config/",
          "mix.exs",
          ".formatter.exs",
          ".credo.exs",
          ".dialyzer_ignore.exs"
        ],
        excluded: [~r"/_build/", ~r"/deps/", "lib/generated/"]
      },
      # Strict also reports low priority issues, so `mix credo` alone gives
      # the same result as CI.
      strict: true,
      checks: %{
        extra: [
          # Mix is not available in a release, so Mix.env/0 in lib/ crashes
          # in production. The bot, which ships as a release, runs this code.
          {Credo.Check.Warning.MixEnv, []},
          # Atoms are never garbage collected; converting HTTP input to atoms
          # can exhaust the atom table.
          {Credo.Check.Warning.UnsafeToAtom, []},
          # Map.get/2 returns nil for a missing key, and piping that into
          # Enum raises.
          {Credo.Check.Warning.MapGetUnsafePass, []},
          # A skipped test needs a comment saying why, or it is forgotten.
          {Credo.Check.Design.SkipTestWithoutComment, []},
          # Each test module states whether it is async instead of silently
          # defaulting to false, which slows the suite for no reason.
          {Credo.Check.Refactor.PassAsyncInTestCases, []},
          # Credo announces this check as a default in its next check update.
          {Credo.Check.Refactor.UtcNowTruncate, []},
          {Credo.Check.Design.DuplicatedCode, [files: %{excluded: ["test/"]}]}
        ]
      }
    }
  ]
}
