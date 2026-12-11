defmodule Bot.Discord.Domain.ForumLockTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumLock
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PermissionOverwrite

  @guild_id "1100000000000000001"
  @bot_user_id "1578564390074974320"

  describe "the @everyone overwrite" do
    test "denies Send Messages on a forum that has none, allowing nothing" do
      forum = forum(permission_overwrites: [])

      expected = %PermissionOverwrite{
        id: @guild_id,
        type: :role,
        allow: 0,
        deny: ForumLock.send_messages()
      }

      assert ForumLock.everyone_overwrite(forum) == expected
    end

    # A server that hides the forum from @everyone, or lets it do more,
    # keeps doing so: only Send Messages changes.
    property "keeps every other bit of an existing @everyone overwrite and never allows Send Messages" do
      send_messages = ForumLock.send_messages()

      check all allow <- permissions(), deny <- permissions() do
        existing = %PermissionOverwrite{id: @guild_id, type: :role, allow: allow, deny: deny}
        forum = forum(permission_overwrites: [member_overwrite(), existing])

        expected = %PermissionOverwrite{
          existing
          | allow: allow &&& bnot(send_messages),
            deny: deny ||| send_messages
        }

        assert ForumLock.everyone_overwrite(forum) == expected
      end
    end
  end

  describe "the bot's overwrite" do
    test "allows the bot what it needs in the forum when it has no overwrite there" do
      forum = forum(permission_overwrites: [])

      expected = %PermissionOverwrite{
        id: @bot_user_id,
        type: :member,
        allow: ForumLock.bot_permissions(),
        deny: 0
      }

      assert ForumLock.bot_overwrite(forum, @bot_user_id) == expected
    end

    # What someone else added to the bot's overwrite stays; only what the
    # bot needs is allowed, and no longer denied.
    property "keeps every other bit of the bot's existing overwrite and denies none of what it needs" do
      bot_permissions = ForumLock.bot_permissions()

      check all allow <- permissions(), deny <- permissions() do
        existing = %PermissionOverwrite{id: @bot_user_id, type: :member, allow: allow, deny: deny}
        role_with_bot_id = %PermissionOverwrite{existing | type: :role, allow: 0, deny: 1024}
        forum = forum(permission_overwrites: [role_with_bot_id, existing])

        expected = %PermissionOverwrite{
          existing
          | allow: allow ||| bot_permissions,
            deny: deny &&& bnot(bot_permissions)
        }

        assert ForumLock.bot_overwrite(forum, @bot_user_id) == expected
      end
    end
  end

  describe "the tags" do
    test "are the bot's seven tags, moderated, on a forum that has none" do
      forum = forum(available_tags: [])

      expected_tags =
        for name <- [
              "Gauging interest",
              "Picking a date",
              "Scheduled",
              "Settling up",
              "Done",
              "Cancelled",
              "Start here"
            ],
            do: %ForumTag{id: nil, name: name, moderated: true, emoji_id: nil, emoji_name: nil}

      assert ForumLock.tags(forum) == {:ok, expected_tags}
    end

    # Run again, or on a forum someone already tagged: the existing tags keep
    # their IDs, so posts keep them, and their emojis, and the forum's own tags
    # are moderated too, since any tag a member could set would let them create
    # posts again.
    test "keep the forum's own tags, moderated, and add only the bot's missing ones after them" do
      ideas = %ForumTag{
        id: "1578694137836730001",
        name: "Ideas",
        moderated: false,
        emoji_id: nil,
        emoji_name: "💡"
      }

      scheduled = %ForumTag{
        id: "1578694137836730002",
        name: "Scheduled",
        moderated: false,
        emoji_id: "1578694137836730099",
        emoji_name: nil
      }

      forum = forum(available_tags: [ideas, scheduled])

      added =
        for name <-
              ["Gauging interest", "Picking a date", "Settling up", "Done", "Cancelled"] ++
                ["Start here"],
            do: %ForumTag{id: nil, name: name, moderated: true, emoji_id: nil, emoji_name: nil}

      expected_tags = [%{ideas | moderated: true}, %{scheduled | moderated: true} | added]

      assert ForumLock.tags(forum) == {:ok, expected_tags}
    end

    # A tag someone already made for one of the bot's, written their own way,
    # stays, with its ID and emoji, so posts keep it. It takes the bot's
    # spelling, so later code finds it by the bot's name.
    test "count a forum's own tag named like one of the bot's, whatever its case and surrounding spaces, under the bot's spelling" do
      done = %ForumTag{
        id: "1578694137836730003",
        name: " done ",
        moderated: false,
        emoji_id: "1578694137836730099",
        emoji_name: nil
      }

      forum = forum(available_tags: [done])

      added =
        for name <- [
              "Gauging interest",
              "Picking a date",
              "Scheduled",
              "Settling up",
              "Cancelled",
              "Start here"
            ],
            do: %ForumTag{id: nil, name: name, moderated: true, emoji_id: nil, emoji_name: nil}

      expected_tags = [%{done | name: "Done", moderated: true} | added]

      assert ForumLock.tags(forum) == {:ok, expected_tags}
    end

    # Someone may have made both "Done" and "done ". Renaming the second would
    # give the forum two tags of one name, which Discord may refuse on every
    # rerun, so only a tag the bot's spelling is free for takes it.
    test "leave a forum's own tag named like one of the bot's as it is when another has the bot's spelling" do
      done = %ForumTag{
        id: "1578694137836730003",
        name: "Done",
        moderated: false,
        emoji_id: nil,
        emoji_name: nil
      }

      other_done = %ForumTag{
        id: "1578694137836730005",
        name: "done ",
        moderated: false,
        emoji_id: nil,
        emoji_name: nil
      }

      forum = forum(available_tags: [done, other_done])
      expected_names = ["Done", "done "]

      {:ok, tags} = ForumLock.tags(forum)

      assert tags |> Enum.take(2) |> Enum.map(& &1.name) == expected_names
    end

    # Of two tags named like one of the bot's, neither spelled as the bot
    # spells it, only the first takes the bot's spelling, for the same
    # reason.
    test "give the bot's spelling to only the first of two tags named like one of the bot's when neither has it" do
      done = %ForumTag{
        id: "1578694137836730003",
        name: "done",
        moderated: false,
        emoji_id: nil,
        emoji_name: nil
      }

      other_done = %ForumTag{
        id: "1578694137836730005",
        name: "DONE ",
        moderated: false,
        emoji_id: nil,
        emoji_name: nil
      }

      forum = forum(available_tags: [done, other_done])
      expected_names = ["Done", "DONE "]

      {:ok, tags} = ForumLock.tags(forum)

      assert tags |> Enum.take(2) |> Enum.map(& &1.name) == expected_names
    end

    # Discord allows a forum at most 20 tags. Deleting the forum's own tags
    # would take them off their posts, so the bot refuses instead.
    for {label, admin_tag_count, expected} <- [
          {"fit when they come to 20", 13, {:ok, 20}},
          {"are refused, with how many they would be, past 20", 14,
           {:error, {:too_many_tags, 21}}}
        ] do
      test "with the bot's missing ones, #{label}" do
        admin_tags =
          for n <- 1..unquote(admin_tag_count),
              do: %ForumTag{
                id: Integer.to_string(1_578_694_137_836_730_000 + n),
                name: "Topic #{n}",
                moderated: false,
                emoji_id: nil,
                emoji_name: nil
              }

        forum = forum(available_tags: admin_tags)

        assert forum |> ForumLock.tags() |> counted() == unquote(Macro.escape(expected))
      end
    end
  end

  describe "the tag lock" do
    # Discord refuses to turn on Require tag while every tag is moderated,
    # so Start here stays open to members until the flag is on. The
    # @everyone deny keeps most of them from posting meanwhile; a member
    # whose role overwrite allows Send Messages can post tagged Start here.
    test "on a forum that does not require a tag yet, sets the tags with Start here open, then requires a tag" do
      forum = forum(available_tags: [], flags: 2)
      {:ok, moderated_tags} = ForumLock.tags(forum)

      expected_tags =
        Enum.map(moderated_tags, fn tag -> %{tag | moderated: tag.name != "Start here"} end)

      expected_flags = 2 ||| ForumLock.require_tag()

      assert ForumLock.tag_lock(forum) == {:ok, {:require_tag, expected_tags, expected_flags}}
    end

    test "leaves open a forum's own Start here tag written its own way" do
      start_here = %ForumTag{
        id: "1578694137836730004",
        name: "start HERE ",
        moderated: true,
        emoji_id: nil,
        emoji_name: nil
      }

      forum = forum(available_tags: [start_here])

      {:ok, {:require_tag, opening_tags, _flags}} = ForumLock.tag_lock(forum)

      assert hd(opening_tags) == %{start_here | name: "Start here", moderated: false}
    end

    # A rerun of /setup: Discord keeps the flag when every tag turns
    # moderated, so one write of the tags does it and the flags stay.
    test "on a forum that already requires a tag, moderates every tag and leaves the flags" do
      forum = forum(available_tags: [], flags: ForumLock.require_tag())
      {:ok, expected_tags} = ForumLock.tags(forum)

      assert ForumLock.tag_lock(forum) == {:ok, {:moderate_tags, expected_tags}}
    end

    test "is refused, with how many tags it would take, when the bot's tags do not fit" do
      admin_tags =
        for n <- 1..14,
            do: %ForumTag{
              id: Integer.to_string(1_578_694_137_836_730_000 + n),
              name: "Topic #{n}",
              moderated: false,
              emoji_id: nil,
              emoji_name: nil
            }

      forum = forum(available_tags: admin_tags)
      expected = ForumLock.tags(forum)

      assert ForumLock.tag_lock(forum) == expected
    end
  end

  # A second lock on post creation: with every tag moderated, a member
  # cannot create a post even if Send Messages is allowed again. Other
  # flags, such as a pinned post's, stay.
  property "the flags require a tag on every post and keep the forum's other flags" do
    require_tag = ForumLock.require_tag()

    check all flags <- integer(0..(2 ** 31 - 1)) do
      forum = forum(flags: flags)

      assert ForumLock.flags(forum) == (flags ||| require_tag)
    end
  end

  # Discord's values, as the spike observed them, the bot's forum
  # permissions with Read Message History, without which Discord lists a
  # post's messages as none: the tests above use the constants, so these
  # pin them.
  test "names Discord's bits for Send Messages, the bot's forum permissions and Require tag, and its tag limit" do
    assert {ForumLock.send_messages(), ForumLock.bot_permissions(), ForumLock.require_tag(),
            ForumLock.max_tags()} ==
             {2048, 292_057_861_120, 16, 20}
  end

  # The outcome of ForumLock.tags/1 with the tags counted.
  defp counted({:ok, tags}), do: {:ok, length(tags)}
  defp counted(error), do: error

  # Discord's permissions fit in 53 bits today.
  defp permissions, do: integer(0..(2 ** 53 - 1))

  # Another overwrite on the forum, which must not be mistaken for the one
  # looked for: a member whose ID is the guild's.
  defp member_overwrite,
    do: %PermissionOverwrite{id: @guild_id, type: :member, allow: 1024, deny: 0}

  defp forum(fields) do
    struct!(
      %Forum{
        id: "1578694137836732426",
        guild_id: @guild_id,
        permission_overwrites: [],
        available_tags: [],
        flags: 0
      },
      fields
    )
  end

  # An event post carries the tag of its event's status, by the name the
  # lock gives it. A draft has no post, and the design names no tag for
  # Took place.
  for {status, expected} <- [
        {"gauging_interest", {:ok, "Gauging interest"}},
        {"picking_a_date", {:ok, "Picking a date"}},
        {"scheduled", {:ok, "Scheduled"}},
        {"settling_up", {:ok, "Settling up"}},
        {"done", {:ok, "Done"}},
        {"cancelled", {:ok, "Cancelled"}},
        {"took_place", :none},
        {"draft", :none}
      ] do
    test "names the tag of an event post whose event is #{status}" do
      assert ForumLock.status_tag(unquote(status)) == unquote(expected)
    end
  end

  # Only Took place is never tagged: its event never goes back to a
  # status with a tag, so a post it lacks can never be created. A draft
  # goes on to a status with a tag, and a status the bot does not know
  # yet (one a newer server added) may have one in a later bot.
  for {status, expected} <- [
        {"took_place", true},
        {"draft", false},
        {"scheduled", false},
        {"cancelled", false},
        {"postponed", false}
      ] do
    test "says whether an event that is #{status} is never tagged" do
      assert ForumLock.never_tagged?(unquote(status)) == unquote(expected)
    end
  end
end
