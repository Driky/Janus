defmodule Bot.Discord.Infrastructure.ForumThreadsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Infrastructure.ForumThreads
  alias Nostrum.Error.ApiError

  setup :set_mox_private
  setup :verify_on_exit!

  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"
  @post_id "1578694137836750001"
  @other_post_id "1578694137836750002"

  describe "member_of_post" do
    # GET /channels/{post id}/thread-members/{user id} answers the
    # thread's member when the user follows the post.
    test "says a user Discord answers as a member of the post's thread is one" do
      user_id = "80351110224678913"

      expect(Bot.DiscordApiMock, :get_thread_member, fn 1_578_694_137_836_750_001,
                                                        80_351_110_224_678_913 ->
        {:ok,
         %Nostrum.Struct.ThreadMember{
           id: 1_578_694_137_836_750_001,
           user_id: 80_351_110_224_678_913
         }}
      end)

      assert ForumThreads.member_of_post(@post_id, user_id) == {:ok, :member}
    end

    # Discord answers Unknown Member (10007) for a user who does not follow
    # the post: an answer, not a refusal.
    test "says a user Discord answers Unknown Member for is not a member of the post's thread" do
      user_id = "80351110224678913"

      unknown_member = %ApiError{
        status_code: 404,
        response: %{code: 10_007, message: "Unknown Member"}
      }

      expect(Bot.DiscordApiMock, :get_thread_member, fn 1_578_694_137_836_750_001,
                                                        80_351_110_224_678_913 ->
        {:error, unknown_member}
      end)

      assert ForumThreads.member_of_post(@post_id, user_id) == {:ok, :not_member}
    end
  end

  describe "list_open_posts" do
    # GET /guilds/{id}/threads/active lists the active threads of the
    # whole guild, as Discord answers it, decoded with string keys.
    test "reads a forum post's ID, owner, title, tags, flags and state" do
      thread = %{
        "id" => @post_id,
        "parent_id" => @forum_id,
        "owner_id" => @bot_user_id,
        "name" => "Start here",
        "flags" => 2,
        "applied_tags" => [@start_here_tag_id],
        "thread_metadata" => %{"archived" => false, "locked" => true}
      }

      expected = %ForumPost{
        id: @post_id,
        owner_id: @bot_user_id,
        name: "Start here",
        applied_tag_ids: [@start_here_tag_id],
        flags: 2,
        archived?: false,
        locked?: true
      }

      expect(Bot.DiscordApiMock, :list_active_guild_threads, fn 1_100_000_000_000_000_001 ->
        {:ok, %{"threads" => [thread], "members" => []}}
      end)

      assert ForumThreads.list_open_posts(@guild_id, @forum_id) == {:ok, [expected]}
    end

    # The listing holds the active threads of every channel of the guild.
    test "leaves out the active threads of other channels" do
      other_channel_id = "1578694137836799999"
      ours = open_thread(@post_id, @forum_id)
      elsewhere = open_thread("1578694137836750009", other_channel_id)

      expect(Bot.DiscordApiMock, :list_active_guild_threads, fn _guild_id ->
        {:ok, %{"threads" => [ours, elsewhere], "members" => []}}
      end)

      {:ok, posts} = ForumThreads.list_open_posts(@guild_id, @forum_id)

      assert Enum.map(posts, & &1.id) == [@post_id]
    end

    # Discord marks a thread's flags and tags optional: one it leaves out
    # has none.
    test "reads a thread without flags or tags as carrying none" do
      thread = open_thread(@post_id, @forum_id)

      expect(Bot.DiscordApiMock, :list_active_guild_threads, fn _guild_id ->
        {:ok, %{"threads" => [thread], "members" => []}}
      end)

      {:ok, [post]} = ForumThreads.list_open_posts(@guild_id, @forum_id)

      assert {post.flags, post.applied_tag_ids} == {0, []}
    end

    # Discord marks a channel's thread_metadata optional and sends it on
    # every thread today; a post without it is neither closed nor locked,
    # so ForumPost holds booleans either way.
    test "reads a thread without thread metadata as open and unlocked" do
      thread = %{
        "id" => @post_id,
        "parent_id" => @forum_id,
        "owner_id" => @bot_user_id,
        "name" => "Start here"
      }

      expect(Bot.DiscordApiMock, :list_active_guild_threads, fn _guild_id ->
        {:ok, %{"threads" => [thread], "members" => []}}
      end)

      {:ok, [post]} = ForumThreads.list_open_posts(@guild_id, @forum_id)

      assert {post.archived?, post.locked?} == {false, false}
    end
  end

  describe "list_closed_posts" do
    # Discord answers at most 100 closed posts a page, newest archived
    # first, and says whether more are older: the next page asks for those
    # archived before the last one it got.
    test "reads every page of the forum's closed posts" do
      older_timestamp = "2026-12-01T10:00:00.000000+00:00"
      first_post = closed_thread("1578694137836750003", "2026-12-04T10:00:00.000000+00:00")
      second_post = closed_thread("1578694137836750002", older_timestamp)
      third_post = closed_thread("1578694137836750001", "2026-11-20T10:00:00.000000+00:00")

      expected_ids = ["1578694137836750003", "1578694137836750002", "1578694137836750001"]

      expect(Bot.DiscordApiMock, :list_public_archived_threads, fn
        1_578_694_137_836_732_426, nil ->
          {:ok, %{"threads" => [first_post, second_post], "has_more" => true}}
      end)

      expect(Bot.DiscordApiMock, :list_public_archived_threads, fn
        1_578_694_137_836_732_426, ^older_timestamp ->
          {:ok, %{"threads" => [third_post], "has_more" => false}}
      end)

      {:ok, posts} = ForumThreads.list_closed_posts(@forum_id)

      assert Enum.map(posts, & &1.id) == expected_ids
    end

    # Listing a forum's closed posts takes Read Message History, and
    # without it Discord answers Missing Access (50001), as measured, not
    # Missing Permissions.
    test "reports Discord's Missing Access as a refusal a Discord server admin can act on" do
      error = %ApiError{status_code: 403, response: %{code: 50_001, message: "Missing Access"}}
      expected = {:error, :missing_access}

      expect(Bot.DiscordApiMock, :list_public_archived_threads, fn _forum_id, nil ->
        {:error, error}
      end)

      assert ForumThreads.list_closed_posts(@forum_id) == expected
    end

    # A page with no thread gives no timestamp to ask for the next one
    # from, so the listing ends there even when Discord says more remain.
    # Only one call is expected, so asking again fails the test.
    test "stops at an empty page even when Discord says more remain" do
      closed_post = closed_thread(@post_id, "2026-12-04T10:00:00.000000+00:00")

      expect(Bot.DiscordApiMock, :list_public_archived_threads, fn _forum_id, nil ->
        {:ok, %{"threads" => [closed_post], "has_more" => true}}
      end)

      expect(Bot.DiscordApiMock, :list_public_archived_threads, fn _forum_id, _before ->
        {:ok, %{"threads" => [], "has_more" => true}}
      end)

      {:ok, posts} = ForumThreads.list_closed_posts(@forum_id)

      assert Enum.map(posts, & &1.id) == [@post_id]
    end

    # Discord marks thread metadata optional, though it sends it on every
    # closed post today: a last post without it gives no timestamp to ask
    # for older ones from, and asking without one would get the newest page
    # again, without end. The listing ends there, and says so in the log.
    # Only one call is expected, so asking again fails the test.
    test "stops at a page whose last post has no archive timestamp, and logs it" do
      closed_post = closed_thread(@post_id, "2026-12-04T10:00:00.000000+00:00")
      post_without_metadata = Map.delete(closed_thread(@other_post_id, nil), "thread_metadata")
      expected_ids = [@post_id, @other_post_id]
      expected_log = "Stopped listing the closed posts of forum #{@forum_id}"

      expect(Bot.DiscordApiMock, :list_public_archived_threads, fn _forum_id, nil ->
        {:ok, %{"threads" => [closed_post, post_without_metadata], "has_more" => true}}
      end)

      {result, log} = with_log(fn -> ForumThreads.list_closed_posts(@forum_id) end)
      {:ok, posts} = result

      assert {Enum.map(posts, & &1.id), log =~ expected_log} == {expected_ids, true}
    end
  end

  # POST /channels/{forum}/threads creates the post and its first message
  # in one call; a locked forum refuses one without a tag (40067). The
  # buttons sit in one action row (type 1), each a primary (style 1)
  # button (type 2).
  test "create_post sends the title, the tags and the first message with its buttons, and gives the post's ID" do
    title = "Start here"
    content = "Plan an event."
    action = StartHere.new_event_action()
    {:ok, button_id} = ButtonId.new(action)
    message = %{content: content, buttons: [%{label: "New event", button_id: button_id}]}

    expected_thread = %{
      name: title,
      applied_tags: [@start_here_tag_id],
      message: %{
        content: content,
        components: [
          %{
            type: 1,
            components: [%{type: 2, style: 1, label: "New event", custom_id: action}]
          }
        ],
        allowed_mentions: %{parse: []}
      }
    }

    expect(Bot.DiscordApiMock, :create_forum_thread, fn
      1_578_694_137_836_732_426, ^expected_thread -> {:ok, %{"id" => @post_id}}
    end)

    assert ForumThreads.create_post(@forum_id, title, [@start_here_tag_id], message) ==
             {:ok, @post_id}
  end

  # A post's first message has the post's own ID, so a rerun updates the
  # text and buttons of the post it finds without remembering anything.
  test "edit_first_message replaces the text and buttons of the message with the post's ID" do
    content = "Plan an event."
    action = StartHere.my_to_do_list_action()
    {:ok, button_id} = ButtonId.new(action)
    message = %{content: content, buttons: [%{label: "My to-do list", button_id: button_id}]}

    expected_changes = %{
      content: content,
      components: [
        %{
          type: 1,
          components: [%{type: 2, style: 1, label: "My to-do list", custom_id: action}]
        }
      ],
      allowed_mentions: :none
    }

    expect(Bot.DiscordApiMock, :edit_message, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_750_001, ^expected_changes -> {:ok, %{}}
    end)

    assert ForumThreads.edit_first_message(@post_id, message) == :ok
  end

  # A moderator can delete a post's first message and keep the post; the
  # message can then no longer be edited (Unknown Message, 10008).
  test "edit_first_message reports a deleted first message as an unknown message" do
    error = %ApiError{status_code: 404, response: %{code: 10_008, message: "Unknown Message"}}
    expected = {:error, :unknown_message}

    expect(Bot.DiscordApiMock, :edit_message, fn _post_id, _message_id, _changes ->
      {:error, error}
    end)

    assert ForumThreads.edit_first_message(@post_id, %{content: "", buttons: []}) == expected
  end

  # Deleting a post deletes its messages with it.
  test "delete_post deletes the post's channel" do
    expect(Bot.DiscordApiMock, :delete_channel, fn 1_578_694_137_836_750_001 -> {:ok, %{}} end)

    assert ForumThreads.delete_post(@post_id) == :ok
  end

  # PATCH /channels/{post} changes a post as it does any channel. A tag
  # sent replaces the post's tags, so the ones it keeps go with it.
  for {label, write, expected_changes} <- [
        {"edit_post sends the post's title and tags",
         quote(do: ForumThreads.edit_post(@post_id, "Start here", ["1", "2"])),
         %{name: "Start here", applied_tags: ["1", "2"]}},
        {"reopen_post opens and unlocks the post", quote(do: ForumThreads.reopen_post(@post_id)),
         %{archived: false, locked: false}},
        {"reopen_closed_post opens the post and leaves its lock as it is",
         quote(do: ForumThreads.reopen_closed_post(@post_id)), %{archived: false}},
        {"close_and_lock_post closes and locks the post",
         quote(do: ForumThreads.close_and_lock_post(@post_id)), %{archived: true, locked: true}},
        {"set_post_flags sends the post's flags",
         quote(do: ForumThreads.set_post_flags(@post_id, 6)), %{flags: 6}}
      ] do
    test label do
      expected_changes = unquote(Macro.escape(expected_changes))

      expect(Bot.DiscordApiMock, :modify_channel, fn
        1_578_694_137_836_750_001, ^expected_changes -> {:ok, %{}}
      end)

      assert unquote(write) == :ok
    end
  end

  # Pinning, unpinning, reopening and deleting take Manage Threads, and creating
  # takes Send Messages: Discord refuses each with Missing Permissions (50013)
  # without them, which becomes a refusal a Discord server admin can act on, as
  # the forums port's do. Every call gets the same mapping.
  for {label, call} <- [
        {"list_open_posts", quote(do: ForumThreads.list_open_posts(@guild_id, @forum_id))},
        {"list_closed_posts", quote(do: ForumThreads.list_closed_posts(@forum_id))},
        {"create_post",
         quote(
           do: ForumThreads.create_post(@forum_id, "Start here", [], %{content: "", buttons: []})
         )},
        {"delete_post", quote(do: ForumThreads.delete_post(@post_id))},
        {"reopen_post", quote(do: ForumThreads.reopen_post(@post_id))},
        {"edit_post", quote(do: ForumThreads.edit_post(@post_id, "Start here", []))},
        {"edit_first_message",
         quote(do: ForumThreads.edit_first_message(@post_id, %{content: "", buttons: []}))},
        {"set_post_flags", quote(do: ForumThreads.set_post_flags(@post_id, 2))}
      ] do
    test "#{label} reports Discord's Missing Permissions as a refusal a Discord server admin can act on" do
      error = %ApiError{
        status_code: 403,
        response: %{code: 50_013, message: "Missing Permissions"}
      }

      expected = {:error, :missing_permissions}

      stub(Bot.DiscordApiMock, :list_active_guild_threads, fn _guild -> {:error, error} end)

      stub(Bot.DiscordApiMock, :list_public_archived_threads, fn _forum, _before ->
        {:error, error}
      end)

      stub(Bot.DiscordApiMock, :create_forum_thread, fn _forum, _thread -> {:error, error} end)
      stub(Bot.DiscordApiMock, :delete_channel, fn _post -> {:error, error} end)
      stub(Bot.DiscordApiMock, :modify_channel, fn _post, _changes -> {:error, error} end)
      stub(Bot.DiscordApiMock, :edit_message, fn _post, _message, _changes -> {:error, error} end)

      assert unquote(call) == expected
    end
  end

  # A forum pins one post: Discord refuses to pin a second (30047), as when
  # another setup pinned its post between this one's listing and pinning.
  test "set_post_flags reports Discord's refusal to pin a second post as another post pinned" do
    error = %ApiError{
      status_code: 400,
      response: %{
        code: 30_047,
        message: "Maximum number pinned threads in this channel reached (1)."
      }
    }

    pinned_flags = 2
    expected = {:error, :another_post_pinned}

    expect(Bot.DiscordApiMock, :modify_channel, fn _post_id, _changes -> {:error, error} end)

    assert ForumThreads.set_post_flags(@post_id, pinned_flags) == expected
  end

  # GET /channels/{id} answers the post as a thread channel, decoded with
  # string keys, since Nostrum's channel struct drops its flags and tags.
  test "fetch_post reads the post with its ID" do
    thread = %{open_thread(@post_id, @forum_id) | "owner_id" => @bot_user_id}

    expected = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Questions",
      applied_tag_ids: [],
      flags: 0,
      archived?: false,
      locked?: false
    }

    expect(Bot.DiscordApiMock, :fetch_channel, fn 1_578_694_137_836_750_001 -> {:ok, thread} end)

    assert ForumThreads.fetch_post(@post_id) == {:ok, expected}
  end

  # A post's first message has the post's own ID. The bot reads the footer
  # of its embed, where a status card carries its post marker.
  test "fetch_first_message reads the footer of the embed of the message with the post's ID" do
    footer_text = "Event ID 0193f1a2-7b3c-7def-8123-456789abcdef"

    message = %Nostrum.Struct.Message{
      embeds: [%Nostrum.Struct.Embed{footer: %Nostrum.Struct.Embed.Footer{text: footer_text}}]
    }

    expect(Bot.DiscordApiMock, :fetch_message, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_750_001 -> {:ok, message}
    end)

    assert ForumThreads.fetch_first_message(@post_id) == {:ok, %{footer: footer_text}}
  end

  # The Start here message is text and buttons, with no embed.
  test "fetch_first_message reads no footer from a message with no embed" do
    expect(Bot.DiscordApiMock, :fetch_message, fn _channel_id, _message_id ->
      {:ok, %Nostrum.Struct.Message{embeds: []}}
    end)

    assert ForumThreads.fetch_first_message(@post_id) == {:ok, %{footer: nil}}
  end

  # The bot looks for a notice it posted among the messages of the post
  # after a snowflake, a page of at most 100 at a time. Discord answers a
  # page newest first; the port gives it oldest first, so the caller pages
  # on from the last.
  test "list_messages_after reads a page of the post's messages after the snowflake, oldest first, with each author and embed footer" do
    after_id = "1578694137836750100"
    footer_text = "Withdrawal 0193f1a2-7b3c-7def-8123-456789abcd01"

    newer = %Nostrum.Struct.Message{
      id: 1_578_694_137_836_750_102,
      author: %Nostrum.Struct.User{id: 1_578_564_390_074_974_320},
      embeds: [%Nostrum.Struct.Embed{footer: %Nostrum.Struct.Embed.Footer{text: footer_text}}]
    }

    older = %Nostrum.Struct.Message{
      id: 1_578_694_137_836_750_101,
      author: %Nostrum.Struct.User{id: 80_351_110_224_678_912},
      embeds: []
    }

    expected = [
      %{id: "1578694137836750101", author_id: "80351110224678912", footer: nil},
      %{id: "1578694137836750102", author_id: @bot_user_id, footer: footer_text}
    ]

    expect(Bot.DiscordApiMock, :list_messages_after, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_750_100, 100 -> {:ok, [newer, older]}
    end)

    assert ForumThreads.list_messages_after(@post_id, after_id) == {:ok, expected}
  end

  # A notice notifies the users its text mentions, and resolves those
  # alone: inside its embed a mention notifies nobody. Nostrum turns
  # `{:users, ids}` into Discord's `users: ids` (see
  # nostrum_allowed_mentions_test.exs).
  test "create_message posts the notice's text, resolving the mentions it lists alone, and its embed" do
    notice = %{
      content: "<@80351110224678913> <@80351110224678914>",
      mentions: ["80351110224678913", "80351110224678914"],
      embed: %{
        description: "<@80351110224678912> withdrew from this event.",
        footer: "Withdrawal 0193f1a2-7b3c-7def-8123-456789abcd01"
      }
    }

    expected_message = %{
      content: "<@80351110224678913> <@80351110224678914>",
      allowed_mentions: {:users, ["80351110224678913", "80351110224678914"]},
      embeds: [
        %{
          description: "<@80351110224678912> withdrew from this event.",
          footer: %{text: "Withdrawal 0193f1a2-7b3c-7def-8123-456789abcd01"}
        }
      ]
    }

    expect(Bot.DiscordApiMock, :create_message, fn
      1_578_694_137_836_750_001, ^expected_message -> {:ok, %Nostrum.Struct.Message{}}
    end)

    assert ForumThreads.create_message(@post_id, notice) == :ok
  end

  # A duplicate withdrawal notice is deleted by its ID in its post; the
  # bot deletes only its own messages, which takes no permission.
  test "delete_message deletes the message in the post" do
    message_id = "1320598918551044201"

    expect(Bot.DiscordApiMock, :delete_message, fn
      1_578_694_137_836_750_001, 1_320_598_918_551_044_201 -> {:ok}
    end)

    assert ForumThreads.delete_message(@post_id, message_id) == :ok
  end

  # Closed posts come newest first. An event's post the bot created but
  # could not record is recent, so one page is all it reads; an unrecorded
  # post deep in the archive is not looked for.
  test "list_recent_closed_posts reads the first page of the forum's closed posts only" do
    page = [closed_thread(@post_id, "2026-12-01T10:00:00.000000+00:00")]

    expect(Bot.DiscordApiMock, :list_public_archived_threads, 1, fn 1_578_694_137_836_732_426,
                                                                    nil ->
      {:ok, %{"threads" => page, "has_more" => true}}
    end)

    {:ok, posts} = ForumThreads.list_recent_closed_posts(@forum_id)

    assert Enum.map(posts, & &1.id) == [@post_id]
  end

  # A status card is an embed, whose description and field values Discord
  # renders timestamp and mention markup in, with its buttons under it in
  # one action row (type 1), each a primary (style 1) button (type 2).
  test "create_post sends a first message that is an embed with its buttons, and no text" do
    title = "Picnic by the lake"
    scheduled_tag_id = "1578694137836731003"
    {:ok, button_id} = ButtonId.new("declare_interest", "0193f1a2-7b3c-7def-8123-456789abcdef")

    embed = %{
      title: title,
      description: "Bring something to share.",
      fields: [%{name: "Organizers", value: "<@80351110224678912>"}],
      footer: "Event ID 0193f1a2-7b3c-7def-8123-456789abcdef",
      controls: [%{label: "Interested", button_id: button_id}]
    }

    expected_thread = %{
      name: title,
      applied_tags: [scheduled_tag_id],
      message: %{
        content: "",
        embeds: [
          %{
            title: title,
            description: "Bring something to share.",
            fields: [%{name: "Organizers", value: "<@80351110224678912>"}],
            footer: %{text: "Event ID 0193f1a2-7b3c-7def-8123-456789abcdef"}
          }
        ],
        components: [
          %{
            type: 1,
            components: [
              %{
                type: 2,
                style: 1,
                label: "Interested",
                custom_id: "declare_interest:0193f1a2-7b3c-7def-8123-456789abcdef"
              }
            ]
          }
        ],
        allowed_mentions: %{parse: []}
      }
    }

    expect(Bot.DiscordApiMock, :create_forum_thread, fn
      1_578_694_137_836_732_426, ^expected_thread -> {:ok, %{"id" => @post_id}}
    end)

    assert ForumThreads.create_post(@forum_id, title, [scheduled_tag_id], %{embed: embed}) ==
             {:ok, @post_id}
  end

  # A redraw replaces the status card in place, its buttons included.
  test "edit_first_message replaces the first message with an embed and its buttons, clearing its text" do
    {:ok, button_id} = ButtonId.new("declare_interest", "0193f1a2-7b3c-7def-8123-456789abcdef")

    embed = %{
      title: "Picnic",
      description: "Bring food.",
      fields: [],
      footer: "Event ID x",
      controls: [%{label: "Interested", button_id: button_id}]
    }

    expected_changes = %{
      content: "",
      embeds: [
        %{title: "Picnic", description: "Bring food.", fields: [], footer: %{text: "Event ID x"}}
      ],
      components: [
        %{
          type: 1,
          components: [
            %{
              type: 2,
              style: 1,
              label: "Interested",
              custom_id: "declare_interest:0193f1a2-7b3c-7def-8123-456789abcdef"
            }
          ]
        }
      ],
      allowed_mentions: :none
    }

    expect(Bot.DiscordApiMock, :edit_message, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_750_001, ^expected_changes -> {:ok, %{}}
    end)

    assert ForumThreads.edit_first_message(@post_id, %{embed: embed}) == :ok
  end

  # The bot makes a Person follow a post by editing its status card to
  # mention them, the mention resolving for them alone. Only the text is
  # sent, never the embed or the buttons, so the edit cannot undo a
  # redraw of the card that ran meanwhile (see the follow-system-line
  # spike).
  test "edit_first_message_text replaces only the text of the message with the post's ID, resolving the mentions of the users it lists" do
    discord_user_id = "80351110224678912"
    text = %{content: "<@#{discord_user_id}>", mentions: [discord_user_id]}

    expected_changes = %{
      content: "<@#{discord_user_id}>",
      allowed_mentions: {:users, [discord_user_id]}
    }

    expect(Bot.DiscordApiMock, :edit_message, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_750_001, ^expected_changes -> {:ok, %{}}
    end)

    assert ForumThreads.edit_first_message_text(@post_id, text) == :ok
  end

  # The mention is edited away once the Person follows: an edit that lists
  # no user resolves no mention at all, Nostrum's `:none` being Discord's
  # `parse: []`, so it pulls nobody in.
  test "edit_first_message_text resolves no mention when it lists no user" do
    text = %{content: "", mentions: []}
    expected_changes = %{content: "", allowed_mentions: :none}

    expect(Bot.DiscordApiMock, :edit_message, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_750_001, ^expected_changes -> {:ok, %{}}
    end)

    assert ForumThreads.edit_first_message_text(@post_id, text) == :ok
  end

  # The status card's organizers are mentions, and a resolved mention makes
  # its user follow the post: a redraw resolves none, so it never pulls
  # anyone in, nor back in once they left the post.
  test "edit_first_message resolves no mention in the status card it draws" do
    {:ok, button_id} = ButtonId.new("declare_interest", "0193f1a2-7b3c-7def-8123-456789abcdef")

    embed = %{
      title: "Picnic",
      description: "Bring food.",
      fields: [%{name: "Organizers", value: "<@80351110224678912>"}],
      footer: "Event ID x",
      controls: [%{label: "Interested", button_id: button_id}]
    }

    expected_allowed_mentions = :none
    test_pid = self()

    expect(Bot.DiscordApiMock, :edit_message, fn _post_id, _message_id, changes ->
      send(test_pid, {:allowed_mentions, Map.fetch(changes, :allowed_mentions)})
      {:ok, %{}}
    end)

    assert ForumThreads.edit_first_message(@post_id, %{embed: embed}) == :ok
    assert_received {:allowed_mentions, {:ok, ^expected_allowed_mentions}}
  end

  # A post created with its status card would make the organizers it
  # mentions follow it, so its first message resolves no mention. The
  # thread is sent as Discord takes it, so the allowed mentions are
  # Discord's own object.
  test "create_post resolves no mention in the first message it sends" do
    title = "Picnic by the lake"
    scheduled_tag_id = "1578694137836731003"
    {:ok, button_id} = ButtonId.new("declare_interest", "0193f1a2-7b3c-7def-8123-456789abcdef")

    embed = %{
      title: title,
      description: "Bring something to share.",
      fields: [%{name: "Organizers", value: "<@80351110224678912>"}],
      footer: "Event ID 0193f1a2-7b3c-7def-8123-456789abcdef",
      controls: [%{label: "Interested", button_id: button_id}]
    }

    expected_allowed_mentions = %{parse: []}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_forum_thread, fn _forum_id, %{message: message} ->
      send(test_pid, {:allowed_mentions, Map.fetch(message, :allowed_mentions)})
      {:ok, %{"id" => @post_id}}
    end)

    assert ForumThreads.create_post(@forum_id, title, [scheduled_tag_id], %{embed: embed}) ==
             {:ok, @post_id}

    assert_received {:allowed_mentions, {:ok, ^expected_allowed_mentions}}
  end

  # An open post of the channel `parent_id`, with no flags and no tags.
  defp open_thread(id, parent_id) do
    %{
      "id" => id,
      "parent_id" => parent_id,
      "owner_id" => "80351110224678912",
      "name" => "Questions",
      "thread_metadata" => %{"archived" => false, "locked" => false}
    }
  end

  # A closed post of the forum, archived at `archive_timestamp`.
  defp closed_thread(id, archive_timestamp) do
    %{
      "id" => id,
      "parent_id" => @forum_id,
      "owner_id" => @bot_user_id,
      "name" => "Start here",
      "applied_tags" => [@start_here_tag_id],
      "thread_metadata" => %{
        "archived" => true,
        "locked" => false,
        "archive_timestamp" => archive_timestamp
      }
    }
  end

  # A confirm request is a reply in the post: its text mentions those it
  # asks, resolving their mentions alone, so they are notified and follow
  # the post, its embed gives the date with the request's marker as its
  # footer, and its buttons are the status card's Going and Can't make it.
  test "post_message posts a reply in the post, resolving the mentions it lists alone" do
    {:ok, going} = ButtonId.new("confirm_attendance", "0193f1a2-7b3c-7def-8123-456789abcdef")
    user_ids = ["80351110224678913", "80351110224678914"]

    message = %{
      content: "The date is set.\n<@80351110224678913> <@80351110224678914>",
      mentions: user_ids,
      embed: %{
        title: "The date is set",
        fields: [%{name: "When", value: "Sat 12 Dec 2026"}],
        footer: "Confirm request, Event version 7"
      },
      buttons: [%{label: "Going", button_id: going}]
    }

    expected = %{
      content: "The date is set.\n<@80351110224678913> <@80351110224678914>",
      embeds: [
        %{
          title: "The date is set",
          fields: [%{name: "When", value: "Sat 12 Dec 2026"}],
          footer: %{text: "Confirm request, Event version 7"}
        }
      ],
      components: [
        %{
          type: 1,
          components: [
            %{
              type: 2,
              style: 1,
              label: "Going",
              custom_id: "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef"
            }
          ]
        }
      ],
      allowed_mentions: {:users, user_ids}
    }

    expect(Bot.DiscordApiMock, :create_message, fn 1_578_694_137_836_750_001, ^expected ->
      {:ok, %Nostrum.Struct.Message{}}
    end)

    assert ForumThreads.post_message(@post_id, message) == :ok
  end

  # A confirm request is looked for in the messages posted after a given
  # one, a page of at most 100 at a time: the bot's own, told apart by
  # their author, with their text and the footer of their embed.
  test "read_messages_after reads a page of the post's messages after the one given, telling the bot's own apart" do
    after_id = "1578694137836760000"
    request_footer = "Confirm request, Event version 7"

    expect(Bot.DiscordApiMock, :bot_user_id, fn -> 1_578_564_390_074_974_320 end)

    expect(Bot.DiscordApiMock, :list_messages_after, fn
      1_578_694_137_836_750_001, 1_578_694_137_836_760_000, 100 ->
        {:ok,
         [
           %Nostrum.Struct.Message{
             id: 1_578_694_137_836_760_002,
             author: %Nostrum.Struct.User{id: 80_351_110_224_678_913},
             content: "See you there",
             embeds: []
           },
           %Nostrum.Struct.Message{
             id: 1_578_694_137_836_760_001,
             author: %Nostrum.Struct.User{id: 1_578_564_390_074_974_320},
             content: "<@80351110224678913>",
             embeds: [
               %Nostrum.Struct.Embed{footer: %Nostrum.Struct.Embed.Footer{text: request_footer}}
             ]
           }
         ]}
    end)

    expected = [
      %PostMessage{id: "1578694137836760002", own?: false, content: "See you there", footer: nil},
      %PostMessage{
        id: "1578694137836760001",
        own?: true,
        content: "<@80351110224678913>",
        footer: request_footer
      }
    ]

    assert ForumThreads.read_messages_after(@post_id, after_id) == {:ok, expected}
  end

  # Before Discord's READY the bot does not know its own user, and so
  # cannot tell its own messages apart: read none, rather than take every
  # message for a member's and ask again people already asked. A moment
  # later READY has come.
  test "read_messages_after reads nothing while the bot does not know its own user yet" do
    expect(Bot.DiscordApiMock, :bot_user_id, fn -> nil end)

    assert ForumThreads.read_messages_after(@post_id, "1578694137836760000") ==
             {:error, :bot_user_unknown}
  end
end
