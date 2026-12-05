defmodule Bot.Discord.Infrastructure.ActingMemberTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ActingMember
  alias Nostrum.Struct.Interaction

  # Interactions built the way Nostrum builds them from Discord's payloads,
  # decoded with atom keys: in a guild the user comes under member, in a DM
  # on its own.
  for {label, payload} <- [
        {"in a guild",
         %{
           id: "1300000000000000001",
           type: 2,
           guild_id: "1100000000000000001",
           member: %{
             nick: "Ada at the club",
             user: %{
               id: "18446744073709551615",
               username: "ada",
               global_name: "Ada Lovelace"
             }
           }
         }},
        {"in a DM",
         %{
           id: "1300000000000000001",
           type: 2,
           user: %{
             id: "18446744073709551615",
             username: "ada",
             global_name: "Ada Lovelace"
           }
         }}
      ] do
    test "takes the user's ID as a decimal string and their global display name #{label}" do
      interaction = Interaction.to_struct(unquote(Macro.escape(payload)))
      expected = %{user_id: "18446744073709551615", display_name: "Ada Lovelace"}

      member = ActingMember.from_interaction(interaction)

      assert Map.take(member, [:user_id, :display_name]) == expected
    end
  end

  # A user who never set a display name on Discord has no global name. One
  # that is only whitespace, such as ideographic spaces, the server would
  # trim to blank and refuse, so that member would never get a Person.
  for {label, global_name} <- [
        {"has no global display name", nil},
        {"has a global display name that is only whitespace", "\u3000 \u3000"}
      ] do
    test "takes the username when the user #{label}" do
      payload = %{
        id: "1300000000000000001",
        type: 2,
        user: %{id: "80351110224678912", username: "ada", global_name: unquote(global_name)}
      }

      expected = %DiscordMember{user_id: "80351110224678912", display_name: "ada"}

      assert payload |> Interaction.to_struct() |> ActingMember.from_interaction() == expected
    end
  end

  # The server the member acts in travels as plain data, the decimal string
  # of the guild's snowflake.
  test "takes the Discord server of a guild interaction as the one the member acts in" do
    payload = %{
      id: "1300000000000000001",
      type: 2,
      guild_id: "1100000000000000001",
      member: %{roles: [], user: %{id: "80351110224678912", username: "ada"}}
    }

    expected_server_id = "1100000000000000001"

    member = payload |> Interaction.to_struct() |> ActingMember.from_interaction()

    assert member.server_id == expected_server_id
  end
end
