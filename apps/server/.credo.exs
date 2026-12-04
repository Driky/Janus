# Credo configuration. Run with `mix credo --strict`, as CI does.
#
# The checks are Credo's defaults plus the opt-in checks under `extra`. Each
# extra check catches a bug or encodes a rule of this project; opt-in checks
# that only express a style preference stay off. apps/bot has the same
# checks; keep the two files in step.
%{
  configs: [
    %{
      name: "default",
      # Every hand-written Elixir file of the app, as for `mix format`.
      files: %{
        included: ["lib/", "test/", "config/", "priv/", "mix.exs", ".formatter.exs", ".credo.exs"],
        excluded: [~r"/_build/", ~r"/deps/"]
      },
      # Strict also reports low priority issues, so `mix credo` alone gives
      # the same result as CI.
      strict: true,
      checks: %{
        extra: [
          # Mix is not available in a release, so Mix.env/0 in lib/ crashes
          # in production. Both apps ship as releases.
          {Credo.Check.Warning.MixEnv, []},
          # Atoms are never garbage collected; converting HTTP or Discord
          # input to atoms can exhaust the atom table.
          {Credo.Check.Warning.UnsafeToAtom, []},
          # Map.get/2 returns nil for a missing key, and piping that into
          # Enum raises.
          {Credo.Check.Warning.MapGetUnsafePass, []},
          # A skipped test needs a comment saying why, or it is forgotten.
          {Credo.Check.Design.SkipTestWithoutComment, []},
          # The Ecto SQL sandbox lets database tests run concurrently, so each
          # test module states whether it is async instead of silently
          # defaulting to false.
          {Credo.Check.Refactor.PassAsyncInTestCases, []},
          # Credo announces this check as a default in its next check update.
          {Credo.Check.Refactor.UtcNowTruncate, []},
          # The Elixir counterpart of fallow's duplication check in apps/web,
          # which also leaves test files out.
          {Credo.Check.Design.DuplicatedCode, [files: %{excluded: ["test/"]}]}
        ]
      }
    }
  ]
}
