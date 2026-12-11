defmodule Bot.Discord.Infrastructure.PublishEventButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "publish_event:#{@event_id}"
  @forum_id "1578694137836732426"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The click updates the card it sits on (a deferred update, type 6):
  # the server publishes for the Person who clicked, stated alone, since
  # no role in the Discord server makes anyone an organizer, and the card
  # shows the event published.
  test "publishes the event for the Person who clicked, redraws the card in place and ends done" do
    interaction = button_interaction(@custom_id)
    expected_request = %{person_id: @person_id}
    expected_footer = %{text: "Status: scheduled."}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :publish_event, fn @event_id, request ->
      send(test_pid, {:published_for, request})
      {:ok, published()}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, %{type: 6}}
    assert_received {:published_for, ^expected_request}
    assert_received {:edited, %{embeds: [%{footer: ^expected_footer}]}}
  end

  # A second click, or two clicks racing: the event is published already,
  # so the card is read again and shows it as it is. Drawing its post,
  # tested on its own, fails here and does not hold the card back.
  test "reads the event again, redraws the card and ends done when it is no longer a draft" do
    interaction = button_interaction(@custom_id)

    recorded = %{
      published()
      | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: "1578694137836750001"}
    }

    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :not_a_draft} end)

    # The Person's read happens once: the recorded post's draw reads for
    # no Person, and nothing reads for the Person again after it.
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, recorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, %{embeds: [%{footer: %{text: "Status: scheduled."}}]}}
    assert ended == :done
  end

  # Published already (a second click, or two clicks racing), but the read
  # that would redraw the card failed: the member is told the event is
  # published, not that publishing failed.
  test "says privately that the event is already published, and ends refused so, when reading it again fails" do
    interaction = button_interaction(@custom_id)
    expected_message = %{content: SetupCard.publish_failure(:already_published), flags: 64}
    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :not_a_draft} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
      {:ok, %{}}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == {:refused, :already_published}
  end

  # The server refused to publish the draft: the card stays a draft as it
  # was, still true, and a private message says why and what to do.
  test "leaves the card as it is, says privately that the Discord server has no forum yet, as no Discord server admin ran /setup there, and ends refused so" do
    reason = :no_forum_channel
    interaction = button_interaction(@custom_id)
    expected_message = %{content: SetupCard.publish_failure(reason), flags: 64}
    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, reason} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
      {:ok, %{}}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == {:refused, reason}
  end

  # A draft's start cannot be changed yet, so the way on is a new draft:
  # the private message carries the button that opens the New event form
  # prefilled from this one.
  test "leaves the card as it is, says privately that the draft's start has passed, with a Draft again button, and ends refused so" do
    reason = :start_passed
    interaction = button_interaction(@custom_id)

    expected_message = %{
      content: SetupCard.publish_failure(reason),
      flags: 64,
      components: [
        %{
          type: 1,
          components: [
            %{type: 2, style: 2, label: "Draft again", custom_id: "draft_again:#{@event_id}"}
          ]
        }
      ]
    }

    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, reason} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
      {:ok, %{}}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == {:refused, reason}
  end

  # No event the Person may see: deleted, or a draft they no longer
  # organize, which the server does not tell apart. The card says so.
  test "redraws the card into a line saying the event is no longer available to the Person, and ends refused as not found" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: SetupCard.no_longer_available(), embeds: [], components: []}
    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # The card stays as it was, still true; a private message says the
  # event was not published and what to do.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"the server refuses", :server_rejects, :rejected},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "leaves the card as it is, says privately that it could not publish and ends refused when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_message = %{content: SetupCard.publish_failure(unquote(reason)), flags: 64}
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

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :publish_event, fn _event_id, _request -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :publish_event, fn _event_id, _request -> {:error, :rejected} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  # A bug in the bot leaves the card as it was too, and is logged without
  # the arguments its stack frames carry.
  test "says privately that it could not publish, logs the crash and ends refused as crashed, when publishing crashes" do
    interaction = button_interaction(@custom_id)
    expected_message = %{content: SetupCard.publish_failure(:crashed), flags: 64}

    expected_line =
      "[error] Publishing the event of the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :publish_event, fn _event_id, _request ->
      raise ArgumentError, "bad port"
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert log =~ expected_line
    refute log =~ "bad port"
    assert ended == {:refused, :crashed}
  end

  # A Publish answered not a draft is the organizer's look at a published
  # event, as Refresh is: one with no post recorded gets it drawn first.
  test "draws the forum post of an event already published that has none" do
    interaction = button_interaction(@custom_id)
    expected_line = "Drawing the forum post of event #{@event_id} from a setup card failed: "

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :not_a_draft} end)

    stub(Bot.ServerMock, :get_event, fn
      @event_id, @person_id -> {:ok, published()}
      @event_id, nil -> {:error, :unavailable}
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
  end

  # A Publish answered not a draft reads the event as Refresh does, so it
  # also repairs a recorded post: the whole post is drawn, its status
  # card edited in place.
  test "draws the whole forum post of an event already published whose post is recorded" do
    interaction = button_interaction(@custom_id)
    post_id = "1578694137836750001"
    bot_user_id = "1578564390074974320"
    scheduled_tag_id = "1578694137836731003"

    recorded = %{
      published()
      | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: post_id}
    }

    open_post = %ForumPost{
      id: post_id,
      owner_id: bot_user_id,
      name: StatusCard.post_title(recorded),
      applied_tag_ids: [scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }

    expected_message = %{embed: StatusCard.card(recorded)}
    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :not_a_draft} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, recorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, recorded} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, bot_user_id} end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id ->
      {:ok,
       %Forum{
         id: @forum_id,
         guild_id: "1100000000000000001",
         permission_overwrites: [],
         available_tags: [
           %ForumTag{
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

    stub(Bot.ForumPostsMock, :fetch_post, fn ^post_id -> {:ok, open_post} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn ^post_id, message ->
      send(test_pid, {:status_card_edited, message})
      :ok
    end)

    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, [open_post]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:status_card_edited, ^expected_message}
    assert ended == :done
  end

  # Publish clicked again draws the post as Refresh does, so the frozen
  # Event's next retry is asked for now too.
  test "asks the server for the next retry of a frozen Event already published now once its post is drawn" do
    interaction = button_interaction(@custom_id)
    post_id = "1578694137836750001"
    bot_user_id = "1578564390074974320"
    scheduled_tag_id = "1578694137836731003"

    frozen = %{
      published()
      | forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: post_id},
        frozen: true
    }

    open_post = %ForumPost{
      id: post_id,
      owner_id: bot_user_id,
      name: StatusCard.post_title(frozen),
      applied_tag_ids: [scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }

    test_pid = self()

    expect(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :not_a_draft} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, frozen} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, frozen} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, bot_user_id} end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id ->
      {:ok,
       %Forum{
         id: @forum_id,
         guild_id: "1100000000000000001",
         permission_overwrites: [],
         available_tags: [
           %ForumTag{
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

    stub(Bot.ForumPostsMock, :fetch_post, fn ^post_id -> {:ok, open_post} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn ^post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn _guild_id, @forum_id -> {:ok, [open_post]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ServerMock, :retry_frozen_event, fn @event_id ->
      send(test_pid, :retry_asked)
      :ok
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received :retry_asked
    assert ended == :done
  end

  # For example once the interaction's token has expired, 15 minutes after
  # the click: the event is published, but the card still shows a draft.
  test "logs a redrawn card Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not redraw the setup card of the button interaction 1300000000000000002 " <>
        "after publishing: "

    stub(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:ok, published()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the card may have been redrawn, and
  # the event was published, which the line must not hide behind a crash.
  test "logs a redrawn card whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that redraws the setup card of the button interaction " <>
        "1300000000000000002 after publishing crashed, so whether Discord got it is unknown: " <>
        "** (exit) time out"

    stub(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:ok, published()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  # The member sees the card as it was and no word of why.
  test "logs a private follow-up Discord refuses and ends refused with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not say that the event of the button interaction 1300000000000000002 " <>
        "was not published: "

    stub(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :rejected} end)

    stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, {:refused, :rejected}}
  end

  # The publish was refused; whether the member was told is not known.
  test "logs a private follow-up whose call crashes and ends refused, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that says the event of the button interaction " <>
        "1300000000000000002 was not published crashed, so whether Discord got it is unknown: " <>
        "** (exit) time out"

    stub(Bot.ServerMock, :publish_event, fn @event_id, _request -> {:error, :rejected} end)

    stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, {:refused, :rejected}}
  end

  defp published do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2099-12-12 18:00:00Z],
        ends_at: ~U[2099-12-12 21:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      },
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}
    }
  end
end
