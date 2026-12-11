defmodule Bot.Discord.Infrastructure.NostrumAllowedMentionsTest do
  use ExUnit.Case, async: true

  alias Nostrum.Api.Helpers

  # ForumThreads hands Nostrum's Message.edit/3 the allowed mentions in
  # Nostrum's own forms, which it turns into Discord's object before the
  # request with this helper. The follow-system-line spike observed
  # Discord's forms `{users: [id]}` and `{parse: []}`: this pins that
  # Nostrum still sends exactly those, so an upgrade that changes the
  # translation fails here.
  for {label, nostrum_form, expected_wire_form} <- [
        {"a mention of one user", {:users, ["80351110224678913"]},
         %{users: ["80351110224678913"]}},
        {"no mention", :none, %{parse: []}}
      ] do
    test "Nostrum sends #{label} as Discord's allowed mentions the spike observed" do
      expected = %{content: "", allowed_mentions: unquote(Macro.escape(expected_wire_form))}

      prepared =
        Helpers.prepare_allowed_mentions(%{
          content: "",
          allowed_mentions: unquote(Macro.escape(nostrum_form))
        })

      assert prepared == expected
    end
  end
end
