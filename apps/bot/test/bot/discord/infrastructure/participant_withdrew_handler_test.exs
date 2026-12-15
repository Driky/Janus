defmodule Bot.Discord.Infrastructure.ParticipantWithdrewHandlerTest do
  use ExUnit.Case, async: true

  import Bot.Test.ProcessLog
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.DomainEventDispatcher
  alias Bot.Discord.Infrastructure.ParticipantWithdrewHandler
  alias Janus.Client.ParticipantWithdrew
  alias Janus.Client.ParticipantWithdrewData
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  setup :set_mox_private
  setup :verify_on_exit!

  @envelope_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"
  @organizer_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @organizer_discord_user_id "80351110224678912"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"

  # The event is scheduled with its post recorded, the participant
  # Withdrawn with a Discord account, the post holding no notice yet.
  setup do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event()} end)

    stub(Bot.ServerMock, :get_person_discord_account_and_name, fn @person_id ->
      {:ok, %{discord_user_id: "80351110224678913", display_name: "Bea"}}
    end)

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(),
         participation_status: "withdrawn",
         roster: []
       }}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)
    :ok
  end

  # The participant withdrew: the organizers are told by a mention in the
  # event's post, the notice marked with this domain event's envelope ID.
  test "tells the organizers in the event's post that the participant withdrew" do
    test_pid = self()

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, notice ->
      send(test_pid, {:posted, notice})
      :ok
    end)

    {result, _log} = with_log(fn -> ParticipantWithdrewHandler.handle_event(withdrew()) end)

    assert result == :ok
    assert_received {:posted, %{mentions: [@organizer_discord_user_id]}}
  end

  # The notice is a one-time message that no later domain event of the
  # Event repeats: skipping a failed one loses it for good, so a failure
  # freezes the Event and the server retries it.
  test "is critical" do
    assert ParticipantWithdrewHandler.critical?()
  end

  # The stream hands every domain event to every handler; the
  # RosterChanged recorded after ParticipantWithdrew has the status card
  # redrawn by its own handler. Any server or Discord call fails the test,
  # since the mocks have no expectation.
  test "leaves every other domain event alone, posting nothing" do
    roster_changed = %RosterChanged{
      id: "0193f1a2-7b3c-7def-8123-000000000002",
      event_id: @event_id,
      event_version: 8,
      type: "RosterChanged",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %RosterChangedData{event_id: @event_id}
    }

    expect(Bot.ServerMock, :get_event, 0, fn _event_id, _person_id -> {:ok, event()} end)

    assert ParticipantWithdrewHandler.handle_event(roster_changed) == :ok
  end

  # A failure a retry could repair fails the handler, which freezes the
  # Event: the server retries it until the notice is posted. The line
  # names the Person by PersonId alone, never their names.
  test "fails, logging why and that the event is frozen, when Discord refuses the notice" do
    expected_line =
      "[error] Telling the organizers of event #{@event_id} that Person #{@person_id} " <>
        "withdrew failed: Discord refused at post_notice: :missing_permissions. " <>
        "The event is frozen until it succeeds."

    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      {:error, :missing_permissions}
    end)

    # The handler logs in the process that runs it, and the tests running
    # alongside log too: the test process's log alone tells that no line
    # names the participant.
    {result, log} =
      with_log_of([self()], fn -> ParticipantWithdrewHandler.handle_event(withdrew()) end)

    assert {result, log =~ expected_line, log =~ "Bea"} ==
             {{:error, {:post_notice, :missing_permissions}}, true, false}
  end

  # Each way a run ends without a failure is logged, the Persons named by
  # PersonId alone: nothing to tell, or the post gone, holds no Event
  # back, and an organizer with no Discord account (a web-only Person)
  # cannot be told until email exists.
  for {label, arrangement, expected_line} <- [
        {"an organizer it could not mention", :web_only_organizer,
         "[info] Organizer 01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12 of event 0193f1a2-7b3c-7def-8123-456789abcdef is not told that Person 01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10 withdrew: they have no Discord account to mention, and email is not built yet."},
        {"no organizer left to mention", :no_organizer_to_mention,
         "[info] Nobody is told that Person 01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10 withdrew from event 0193f1a2-7b3c-7def-8123-456789abcdef: no organizer is left to mention."},
        {"a participant who came back", :came_back,
         "[info] Nobody is told that Person 01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10 withdrew from event 0193f1a2-7b3c-7def-8123-456789abcdef: the Person is no longer Withdrawn, having come back since."},
        {"a duplicate notice Discord refused to delete", :duplicate_left,
         "[warning] The forum post 1578694137836750001 of event 0193f1a2-7b3c-7def-8123-456789abcdef keeps a duplicate withdrawal notice, message 1320598918551044101, that Discord refused to delete: :missing_permissions. The notice is posted; the duplicate stays until a moderator deletes it."},
        {"a sweep for duplicate notices that stopped", :sweep_stopped,
         "[warning] The sweep for duplicate withdrawal notices in the forum post 1578694137836750001 of event 0193f1a2-7b3c-7def-8123-456789abcdef stopped: reading the channel's messages failed: :missing_access. The notice is posted; duplicates may remain until a moderator deletes them."},
        {"a sweep for duplicate notices that stopped after finding the notice posted already",
         :sweep_stopped_already_posted,
         "[info] The sweep for duplicate withdrawal notices in the forum post 1578694137836750001 of event 0193f1a2-7b3c-7def-8123-456789abcdef stopped: reading the channel's messages failed: :missing_access. The notice was posted already and this run posted none; duplicates of other runs may remain until a moderator deletes them."},
        {"a post a moderator deleted", :post_gone,
         "[warning] Nobody is told that Person 01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10 withdrew from event 0193f1a2-7b3c-7def-8123-456789abcdef: its forum post 1578694137836750001 is gone from Discord (a moderator deleted it), and no other post can be recorded for the event."}
      ] do
    test "logs #{label}, and succeeds" do
      arrange(unquote(arrangement))

      {result, log} = with_log(fn -> ParticipantWithdrewHandler.handle_event(withdrew()) end)

      assert {result, log =~ unquote(expected_line)} == {:ok, true}
    end
  end

  defp arrange(:web_only_organizer) do
    organizers = [
      %EventOrganizer{
        person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12",
        display_name: "Cy",
        discord_user_id: nil
      },
      %EventOrganizer{
        person_id: @organizer_id,
        display_name: "Ada",
        discord_user_id: @organizer_discord_user_id
      }
    ]

    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      {:ok, %{event() | organizers: organizers}}
    end)

    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)
  end

  defp arrange(:no_organizer_to_mention),
    do:
      stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
        {:ok, %{event() | organizers: []}}
      end)

  defp arrange(:came_back),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:ok,
         %PersonalEventView{
           person_id: @person_id,
           event: event(),
           participation_status: "going",
           roster: []
         }}
      end)

  # Two bots of an overlapping deploy both posted; this run's sweep finds
  # both notices, and Discord refuses to delete the newer.
  defp arrange(:duplicate_left) do
    older_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1320598918551044101"}

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)
    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
      {:ok, [older_notice, newer_notice]}
    end)

    stub(Bot.PostMessagesMock, :delete_message, fn @post_id, _message_id ->
      {:error, :missing_permissions}
    end)
  end

  defp arrange(:sweep_stopped) do
    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)
    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
      {:error, :missing_access}
    end)
  end

  # A replay finds the notice its first run posted; its sweep is refused.
  defp arrange(:sweep_stopped_already_posted) do
    notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
      {:ok, [notice]}
    end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
      {:error, :missing_access}
    end)
  end

  defp arrange(:post_gone),
    do:
      stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
        {:error, :unknown_channel}
      end)

  # The dispatcher hands the failure on for the stream to freeze the
  # Event, rather than move past it: the notice would otherwise be lost.
  test "has the dispatcher return a critical failure naming it when the notice fails" do
    position = "7421-60"
    task_supervisor = start_supervised!(Task.Supervisor)

    expected_error =
      "The domain event handler Bot.Discord.Infrastructure.ParticipantWithdrewHandler failed " <>
        "on ParticipantWithdrew #{@envelope_id} (position #{position}): " <>
        "it returned {:error, {:post_notice, :missing_permissions}}"

    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      {:error, :missing_permissions}
    end)

    {result, _log} =
      with_log(fn ->
        DomainEventDispatcher.dispatch(withdrew(), position,
          handlers: [ParticipantWithdrewHandler],
          task_supervisor: task_supervisor,
          timeout: 15_000
        )
      end)

    assert result == {:critical_failure, expected_error}
  end

  defp withdrew do
    %ParticipantWithdrew{
      id: @envelope_id,
      event_id: @event_id,
      event_version: 7,
      type: "ParticipantWithdrew",
      occurred_at: ~U[2026-12-01 18:30:00Z],
      data: %ParticipantWithdrewData{event_id: @event_id, person_id: @person_id}
    }
  end

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
      organizers: [
        %EventOrganizer{
          person_id: @organizer_id,
          display_name: "Ada",
          discord_user_id: @organizer_discord_user_id
        }
      ]
    }
  end
end
