defmodule Bot.Discord.Infrastructure.NostrumBotTest do
  # Not async: the test sets the bot token in the application environment.
  use ExUnit.Case, async: false

  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.NostrumBot

  # A token as Discord issues them: the bot's user ID in base 64, then
  # two parts this test never reads.
  @bot_user_id 1_578_564_390_074_974_320
  @token Base.encode64(Integer.to_string(@bot_user_id), padding: false) <> ".Gabcde.signature"

  setup do
    Application.put_env(:bot, :discord_bot_token, @token)
    on_exit(fn -> Application.delete_env(:bot, :discord_bot_token) end)
  end

  # Nostrum 0.11 no longer starts a bot by itself: the bot supervises
  # Nostrum.Bot with its consumer, the one intent READY and the guild
  # events need, and its token, handed over as a function so that it
  # shows in no stack trace.
  test "starts Nostrum's bot with the consumer, the guilds intent and the token, wrapped" do
    %{consumer: consumer, intents: intents, wrapped_token: wrapped_token} = NostrumBot.options()

    assert {consumer, intents, wrapped_token.()} == {Consumer, [:guilds], @token}
  end

  # One bot runs, so Nostrum finds it for every call, whichever process
  # makes it: the supervisor's child is Nostrum's own, under the name
  # Nostrum reads from the token, the bot's user ID.
  test "is supervised as Nostrum's bot, named by the user ID in its token" do
    spec = NostrumBot.child_spec([])

    assert {spec.id, spec.type, elem(spec.start, 0)} == {@bot_user_id, :supervisor, Nostrum.Bot}
  end
end
