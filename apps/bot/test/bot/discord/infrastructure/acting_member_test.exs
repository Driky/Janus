defmodule Bot.Discord.Infrastructure.ActingMemberTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Infrastructure.ActingMember
  alias Nostrum.Struct.Interaction

  # Interactions built from the payloads Discord sends, the way Nostrum
  # builds them: in a guild the user comes under member, in a DM on its own.
  for {label, payload} <- [
        {"in a guild",
         %{
           "id" => "1300000000000000001",
           "type" => 2,
           "guild_id" => "1100000000000000001",
           "member" => %{
             "nick" => "Ada at the club",
             "user" => %{
               "id" => "18446744073709551615",
               "username" => "ada",
               "global_name" => "Ada Lovelace"
             }
           }
         }},
        {"in a DM",
         %{
           "id" => "1300000000000000001",
           "type" => 2,
           "user" => %{
             "id" => "18446744073709551615",
             "username" => "ada",
             "global_name" => "Ada Lovelace"
           }
         }}
      ] do
    test "takes the user's ID as a decimal string and their global display name #{label}" do
      interaction = Interaction.to_struct(unquote(Macro.escape(payload)))
      expected = %DiscordMember{user_id: "18446744073709551615", display_name: "Ada Lovelace"}

      assert ActingMember.from_interaction(interaction) == expected
    end
  end
end
