defmodule Bot.DiscordSetup.EnvFileTest do
  use ExUnit.Case, async: true

  alias Bot.DiscordSetup.EnvFile

  test "adds each setting as a single-quoted line to an empty file" do
    settings = [
      {"DISCORD_BOT_TOKEN", "a.bot-token"},
      {"DISCORD_TEST_GUILD_ID", "1100000000000000001"}
    ]

    expected = "DISCORD_BOT_TOKEN='a.bot-token'\nDISCORD_TEST_GUILD_ID='1100000000000000001'\n"

    assert EnvFile.merge("", settings) == expected
  end
end
