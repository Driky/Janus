defmodule Bot.Discord.Infrastructure.RefreshSetupCardButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "refresh_setup_card:#{@event_id}"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @scheduled_tag_id "1578694137836731003"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The card is a snapshot: a click reads the event again, for the Person
  # who clicked, and redraws the card in place (a deferred update, type 6).
  test "reads the event again for the Person who clicked, redraws the card in place and ends done" do
    interaction = button_interaction(@custom_id)
    retitled = %{event() | title: "Picnic by the river"}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, retitled} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, %{type: 6}}
    assert_received {:edited, %{embeds: [%{title: "Picnic by the river"}]}}
  end

  # A draft whose start has passed cannot be published, so the card drawn
  # now offers to draft it again rather than a Publish the server could
  # only refuse.
  test "redraws the card of a draft whose start has passed with Draft again in place of Publish" do
    interaction = button_interaction(@custom_id)

    passed = %{
      event()
      | schedule: %{
          event().schedule
          | starts_at: ~U[2020-12-12 18:00:00Z],
            ends_at: ~U[2020-12-12 21:00:00Z]
        }
    }

    expected_labels = ["Draft again", "Refresh", "Set place", "Cancel event"]
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, passed} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{components: [%{components: buttons}]}}
    assert Enum.map(buttons, & &1.label) == expected_labels
  end

  # A card stays on screen after its event is published, so a click can
  # read an event that is no longer a draft.
  test "redraws the card of an event that is no longer a draft, with its status" do
    interaction = button_interaction(@custom_id)
    scheduled = %{event() | status: "scheduled"}
    expected_footer = %{text: "Status: scheduled."}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, scheduled} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{embeds: [%{footer: ^expected_footer}]}}
  end

  # The repair path: the EventPublished handler could not draw the post
  # (the server is still retrying it, or a Janus admin dismissed it), so
  # the organizer's Refresh draws it, then the card names it.
  test "draws the forum post of a published event that has none, then names it on the card" do
    interaction = button_interaction(@custom_id)
    forum_id = "1578694137836732426"
    post_id = "1578694137836750001"

    without_post = %{
      event()
      | status: "scheduled",
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: forum_id, post_id: nil}
    }

    with_post = %{
      without_post
      | forum_post: %EventForumPost{forum_channel_id: forum_id, post_id: post_id}
    }

    expected_field = %{name: "Forum post", value: "<##{post_id}>"}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn
      @event_id, @person_id ->
        if Process.get(:recorded?), do: {:ok, with_post}, else: {:ok, without_post}

      @event_id, nil ->
        {:ok, without_post}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, "1578564390074974320"} end)

    stub(Bot.ForumsMock, :fetch_forum, fn ^forum_id ->
      {:ok,
       %Bot.Discord.Domain.Forum{
         id: forum_id,
         guild_id: "1100000000000000001",
         permission_overwrites: [],
         available_tags: [
           %Bot.Discord.Domain.ForumTag{
             id: "1578694137836731003",
             name: "Scheduled",
             moderated: true,
             emoji_id: nil,
             emoji_name: nil
           }
         ],
         flags: 16
       }}
    end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, ^forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn ^forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn ^forum_id, _title, _tag_ids, _message ->
      {:ok, post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, ^post_id ->
      Process.put(:recorded?, true)
      {:ok, with_post}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{embeds: [%{fields: fields}]}}
    assert List.last(fields) == expected_field
  end

  # A post left wrong once recorded (closed for quiet, a title and tag a
  # status change no handler saw left behind, a duplicate a sweep could
  # not delete) is repaired by the organizer's Refresh: it draws the
  # whole post, then redraws the card.
  test "draws the whole forum post of a published event whose post is recorded, then redraws the card" do
    interaction = button_interaction(@custom_id)
    forum_id = "1578694137836732426"
    post_id = "1578694137836750001"
    duplicate_id = "1578694137836750007"
    bot_user_id = "1578564390074974320"
    scheduled_tag_id = "1578694137836731003"

    recorded = %{
      event()
      | status: "scheduled",
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: forum_id, post_id: post_id}
    }

    title = StatusCard.post_title(recorded)

    closed_and_untagged = %ForumPost{
      id: post_id,
      owner_id: bot_user_id,
      name: "Picnic",
      applied_tag_ids: [],
      flags: 0,
      archived?: true,
      locked?: false
    }

    duplicate = %ForumPost{
      closed_and_untagged
      | id: duplicate_id,
        name: title,
        applied_tag_ids: [scheduled_tag_id],
        archived?: false
    }

    expected_calls = [
      :reopened,
      :status_card_edited,
      {:retitled, title, [scheduled_tag_id]},
      {:deleted, duplicate_id},
      :setup_card_edited
    ]

    test_pid = self()

    # The Person's read happens once: the draw reads for no Person, and
    # the recorded post needs no read again for the card to name it.
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, recorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, recorded} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, bot_user_id} end)

    stub(Bot.ForumsMock, :fetch_forum, fn ^forum_id ->
      {:ok,
       %Bot.Discord.Domain.Forum{
         id: forum_id,
         guild_id: "1100000000000000001",
         permission_overwrites: [],
         available_tags: [
           %Bot.Discord.Domain.ForumTag{
             id: scheduled_tag_id,
             name: "Scheduled",
             moderated: true,
             emoji_id: nil,
             emoji_name: nil
           }
         ],
         flags: 16
       }}
    end)

    stub(Bot.ForumPostsMock, :fetch_post, fn ^post_id -> {:ok, closed_and_untagged} end)

    stub(Bot.ForumPostsMock, :reopen_closed_post, fn ^post_id ->
      send(test_pid, :reopened)
      :ok
    end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn ^post_id, _message ->
      send(test_pid, :status_card_edited)
      :ok
    end)

    stub(Bot.ForumPostsMock, :edit_post, fn ^post_id, title, tag_ids ->
      send(test_pid, {:retitled, title, tag_ids})
      :ok
    end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, ^forum_id -> {:ok, [duplicate]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn ^forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :fetch_first_message, fn ^duplicate_id ->
      {:ok, %{footer: StatusCard.post_marker(@event_id)}}
    end)

    stub(Bot.ForumPostsMock, :delete_post, fn duplicate_id ->
      send(test_pid, {:deleted, duplicate_id})
      :ok
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      send(test_pid, :setup_card_edited)
      {:ok, %{}}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert received_in_order(length(expected_calls)) == expected_calls
  end

  # The draw repaired what the frozen Event's head failed on, so the
  # server need not wait for its next scheduled retry, up to 10 minutes,
  # while the post's counts stay paused: the bot asks for it now.
  test "asks the server for the next retry of a frozen Event now once its post is drawn" do
    interaction = button_interaction(@custom_id)
    frozen = %{recorded_event() | frozen: true}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, frozen} end)
    stub_drawing(frozen)

    expect(Bot.ServerMock, :retry_frozen_event, fn @event_id ->
      send(test_pid, :retry_asked)
      :ok
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received :retry_asked
  end

  # Nothing is held back for an Event that is not frozen. The mock has no
  # expectation for the call, so making it fails the test.
  test "asks for no retry of an Event that is not frozen once its post is drawn" do
    interaction = button_interaction(@custom_id)
    not_frozen = %{recorded_event() | frozen: false}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, not_frozen} end)
    stub_drawing(not_frozen)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      send(test_pid, :setup_card_edited)
      {:ok, %{}}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received :setup_card_edited
  end

  # The draw repaired nothing, so the scheduled retry is as good as any.
  # The mock has no expectation for the call, so making it fails the test.
  test "asks for no retry of a frozen Event when drawing its post fails" do
    interaction = button_interaction(@custom_id)
    frozen = %{recorded_event() | frozen: true}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, frozen} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      send(test_pid, :setup_card_edited)
      {:ok, %{}}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received :setup_card_edited
  end

  # The server retries on its schedule all the same, so the organizer sees
  # the card as after any Refresh; the server client logged why.
  test "redraws the card and ends done when asking for the frozen Event's retry fails" do
    interaction = button_interaction(@custom_id)
    frozen = %{recorded_event() | frozen: true}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, frozen} end)
    stub_drawing(frozen)
    expect(Bot.ServerMock, :retry_frozen_event, fn @event_id -> {:error, :unreachable} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      send(test_pid, :setup_card_edited)
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received :setup_card_edited
    assert ended == :done
  end

  # Drawing the post is a repair: when it fails, the card still redraws,
  # saying the post is on its way, and the log says why.
  test "redraws the card of a published event saying its post is on its way when drawing the post fails" do
    interaction = button_interaction(@custom_id)
    forum_id = "1578694137836732426"

    without_post = %{
      event()
      | status: "scheduled",
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: forum_id, post_id: nil}
    }

    expected_value = "On its way to <##{forum_id}>. Refresh this card to see it."

    expected_line =
      "[warning] Drawing the forum post of event #{@event_id} from a setup card failed: " <>
        "the server failed at read_event: :unavailable"

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn
      @event_id, @person_id -> {:ok, without_post}
      @event_id, nil -> {:error, :unavailable}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{embeds: [%{fields: fields}]}}
    assert {List.last(fields).value, log =~ expected_line} == {expected_value, true}
  end

  # The event took place before any draw created its post (the first
  # draw failed, and the scheduler marked it took place while the Event
  # was frozen): no draw can ever create it, so the log says so, as the
  # EventPublished handler's does, rather than that the post is on its
  # way.
  test "logs that a took place event with no forum post gets none until it is done" do
    interaction = button_interaction(@custom_id)

    took_place = %{
      event()
      | status: "took_place",
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}
    }

    expected_line =
      "[warning] The event #{@event_id} has no forum post, and its status, took_place, has " <>
        "no tag to create one with, so it gets no post until it is done, when its archiving " <>
        "draws the post closed and locked. The setup card says so."

    stub(Bot.ServerMock, :get_event, fn @event_id, _person_id -> {:ok, took_place} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
  end

  # Redrawing a recorded post is a repair too: when it fails, the card
  # still redraws, naming the post, and the log says why and what draws
  # the post again.
  test "redraws the card of a published event naming its recorded post, and logs why, when drawing the post fails" do
    interaction = button_interaction(@custom_id)
    forum_id = "1578694137836732426"
    post_id = "1578694137836750001"

    recorded = %{
      event()
      | status: "scheduled",
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: forum_id, post_id: post_id}
    }

    expected_field = %{name: "Forum post", value: "<##{post_id}>"}

    expected_line =
      "[warning] Redrawing the forum post #{post_id} of event #{@event_id} from a setup card " <>
        "failed: the server failed at read_event: :unavailable. The card shows the event as " <>
        "read; another Refresh of the card draws the post again."

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, recorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{embeds: [%{fields: fields}]}}
    assert {List.last(fields), log =~ expected_line} == {expected_field, true}
  end

  # The server does not tell a draft the Person may no longer see from a
  # missing event, and neither does the card.
  test "redraws the card into a line saying the event is no longer available to the Person, and ends refused as not found" do
    interaction = button_interaction(@custom_id)

    expected_edit = %{
      content: "This event is no longer available to you.",
      embeds: [],
      components: []
    }

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # The card stays as it was, still true as of its last refresh; a new
  # private message says the refresh failed and what to do.
  for {label, arrangement, expected_content, reason} <- [
        {"the server is unavailable", :server_unavailable,
         "Could not refresh this card: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the Person could not be resolved", :person_unresolved,
         "Could not refresh this card: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the server refuses", :server_rejects,
         "Could not refresh this card: the server refused. Ask whoever runs the bot, whose log says why.",
         :rejected},
        {"resolving the Person crashed", :resolution_crashed,
         "Could not refresh this card: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot.",
         :crashed}
      ] do
    test "leaves the card as it is, says privately that it could not refresh and ends refused when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_message = %{content: unquote(expected_content), flags: 64}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # A bug in the bot leaves the card as it was too, and is logged without
  # the arguments its stack frames carry.
  test "says privately that the card could not refresh, logs the crash and ends refused as crashed, when reading the event crashes" do
    interaction = button_interaction(@custom_id)
    expected_message = %{content: SetupCard.refresh_failure(:crashed), flags: 64}

    expected_line =
      "[error] Refreshing the setup card of the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
      raise ArgumentError, "bad port"
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert log =~ expected_line
    assert ended == {:refused, :crashed}
  end

  # Drawing the card is guarded like reading the event. A server that
  # breaks the contract, answering a duration of 0 minutes, which the
  # generated client does not check, makes the card refuse the event.
  test "says privately that the card could not refresh, logs the crash and ends refused as crashed, when drawing the card crashes" do
    interaction = button_interaction(@custom_id)
    unwritable = %{event() | schedule: %{event().schedule | duration_minutes: 0}}
    expected_message = %{content: SetupCard.refresh_failure(:crashed), flags: 64}

    expected_line =
      "[error] Refreshing the setup card of the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:ok, unwritable} end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert log =~ expected_line
    assert ended == {:refused, :crashed}
  end

  # Discord can refuse the edit or the message, as when the card vanished;
  # nothing can answer then, so the bot logs it.
  for {label, arrangement, expected_line, expected_outcome} <- [
        {"the redrawn card", :edit_refused,
         "[error] Could not refresh the setup card of the button interaction 1300000000000000002: ",
         {:answer_failed, :done}},
        {"the private notice", :notice_refused,
         "[error] Could not say that the setup card of the button interaction 1300000000000000002 was not refreshed: ",
         {:answer_failed, {:refused, :unavailable}}}
      ] do
    test "logs that Discord refused #{label} and ends the click with its answer failed" do
      interaction = button_interaction(@custom_id)
      refusal = {:error, %Nostrum.Error.ApiError{status_code: 404, response: %{code: 10_015}}}

      arrange(unquote(arrangement))
      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> refusal end)
      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message -> refusal end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert log =~ unquote(expected_line)
      assert ended == unquote(Macro.escape(expected_outcome))
    end
  end

  # An exit is not Discord refusing: the edit or the message may have
  # reached it, so whether the member saw the answer is not known.
  for {label, arrangement, expected_line, expected_outcome} <- [
        {"the redrawn card", :edit_refused,
         "[error] The call to Discord that refreshes the setup card of the button interaction 1300000000000000002 crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, :done}},
        {"the private notice", :notice_refused,
         "[error] The call to Discord that says the setup card of the button interaction 1300000000000000002 was not refreshed crashed, so whether Discord got it is unknown: ** (exit) time out",
         {:answer_unknown, {:refused, :unavailable}}}
      ] do
    test "logs that the call for #{label} crashed and ends the click with whether its answer arrived unknown" do
      interaction = button_interaction(@custom_id)

      arrange(unquote(arrangement))

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        exit(:timeout)
      end)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
        exit(:timeout)
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert log =~ unquote(expected_line)
      refute log =~ "The handler of"
      assert ended == unquote(Macro.escape(expected_outcome))
    end
  end

  defp arrange(:edit_refused),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:ok, event()} end)

  defp arrange(:notice_refused), do: arrange(:server_unavailable)

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "draft",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2099-12-12 18:00:00Z],
        ends_at: ~U[2099-12-12 21:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      }
    }
  end

  # A published event whose post is recorded, open, titled and tagged as
  # its status asks.
  defp recorded_event do
    %{
      event()
      | status: "scheduled",
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id}
    }
  end

  # The draw of `recorded`'s post, read for no Person, succeeding: the
  # post is redrawn in place and the forum holds no duplicate.
  defp stub_drawing(recorded) do
    post = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: StatusCard.post_title(recorded),
      applied_tag_ids: [@scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, recorded} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, [post]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
  end

  defp forum do
    %Bot.Discord.Domain.Forum{
      id: @forum_id,
      guild_id: "1100000000000000001",
      permission_overwrites: [],
      available_tags: [
        %Bot.Discord.Domain.ForumTag{
          id: @scheduled_tag_id,
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
