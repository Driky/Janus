defmodule Mix.Tasks.Discord.Setup do
  @shortdoc "Stores the bot token and the test guild ID in apps/bot/.env"

  @moduledoc """
  Asks for the Discord bot token, checks it with Discord, picks the test
  guild and writes both to `apps/bot/.env`, which `config/runtime.exs` reads
  once the shell has loaded it.

      $ mix discord.setup

  In a terminal it reads the token with the input hidden. Piped in, for
  example from a password manager's command line, it reads the token from
  standard input:

      $ <command that prints the token> | mix discord.setup

  It then:

    1. checks the token with Discord's API (`GET /users/@me`) and names the
       bot. A token Discord rejects stops the task and writes nothing;
    2. lists the guilds the bot is in and asks which one to test in. With
       one, it proposes it; with several, it numbers them; with none, it
       prints the link that adds the bot to a server and waits. The test
       guild can be skipped: it is optional;
    3. writes `DISCORD_BOT_TOKEN` and `DISCORD_TEST_GUILD_ID` to
       `apps/bot/.env`, keeping its other lines, readable by you only (mode
       0600). It refuses if git does not ignore the file.

  Run again, it offers to keep the token in `.env` (still checked with
  Discord) and proposes the test guild already there.

  It is a developer tool: it compiles in dev and test only, so it is not in
  the release, and `MIX_ENV=prod mix discord.setup` finds no such task. It
  does not start the bot or read `config/runtime.exs`, so it runs without
  the variables it sets.
  """

  # Mix tasks live outside every boundary namespace; this one is the entry
  # point of the setup tool, so it is checked as part of it.
  use Boundary, classify_to: Bot.DiscordSetup
  use Mix.Task

  alias Bot.DiscordSetup.EnvFile
  alias Bot.DiscordSetup.Httpc
  alias Bot.DiscordSetup.Terminal

  @impl Mix.Task
  def run([]) do
    setup = %{
      env_path: Path.join(Path.dirname(Mix.Project.project_file()), ".env"),
      terminal: Terminal.system(),
      get: &Httpc.get/2,
      ignored?: &EnvFile.git_ignored?/1
    }

    case Bot.DiscordSetup.run(setup) do
      :ok -> :ok
      {:error, message} -> Mix.raise(message)
    end
  end

  def run(_args), do: Mix.raise("mix discord.setup takes no arguments.")
end
