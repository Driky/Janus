defmodule Bot.Discord.Infrastructure.OpenSetupCardButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.SetupCardMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @drafter_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "open_setup_card:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # A deferred private reply (type 5, flag 64) is a message of its own, so
  # the Overview tab stays as it was. The Person who clicked is not the
  # one who drafted the event. The click only reads: the mocks of the
  # forum and its posts expect no call, so drawing the post fails the test.
  test "answers an organizer who did not draft the event with its setup card as the event is now, in a new private message, and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}
    expected_edit = event() |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()

    expected_labels = [
      ["Refresh", "Set date", "Pick date", "Open date poll", "Set place"],
      ["Cancel event"]
    ]

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:edited, ^expected_edit}

    assert Enum.map(expected_edit.components, fn row -> Enum.map(row.components, & &1.label) end) ==
             expected_labels
  end

  # A draft's card is the only place to publish it from. Once its start has
  # passed, it can only be drafted again.
  for {label, starts_at, first_label} <- [
        {"a draft, with Publish", ~U[2099-12-12 18:00:00Z], "Publish"},
        {"a draft whose start has passed, with Draft again", ~U[2020-12-12 18:00:00Z],
         "Draft again"}
      ] do
    test "answers an organizer with the setup card of #{label}" do
      interaction = button_interaction(@custom_id)
      draft = draft(unquote(Macro.escape(starts_at)))
      expected_labels = [unquote(first_label), "Refresh", "Set place", "Cancel event"]
      test_pid = self()

      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, draft} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, %{components: [%{components: buttons}]}}
      assert {Enum.map(buttons, & &1.label), ended} == {expected_labels, :done}
    end
  end

  # The button was drawn while the Person organized the event, which they
  # do no more when they click it: the server still lets them read a
  # published event, so the bot reads its organizers again.
  test "draws no card for a Person who organizes the event no more, says privately why and ends refused" do
    interaction = button_interaction(@custom_id)
    no_longer_theirs = %{event() | organizers: [organizer(@drafter_id)]}

    expected_edit = %{
      content: "Could not open the setup card: only the event's organizers can open it."
    }

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, no_longer_theirs} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_an_organizer}
  end

  # The private message says why there is no card, and the Overview tab
  # stays as it was: clicking its button again is safe, since it only
  # reads.
  for {label, arrangement, expected_content, reason} <- [
        {"there is no event the Person may see", :event_not_found,
         "This event is no longer available to you.", :not_found},
        {"the server is unavailable", :server_unavailable,
         "Could not open the setup card: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the Person could not be resolved", :person_unresolved,
         "Could not open the setup card: the server could not be reached or failed. Try again in a moment.",
         :unavailable},
        {"the server refuses", :server_rejects,
         "Could not open the setup card: the server refused. Ask whoever runs the bot, whose log says why.",
         :rejected},
        {"resolving the Person crashed", :resolution_crashed,
         "Could not open the setup card: something went wrong in the bot. Try again, and if it happens again, ask whoever runs the bot.",
         :crashed}
      ] do
    test "draws no card, says privately why and ends refused when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_edit = %{content: unquote(expected_content)}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer. Drawing the card is guarded
  # like reading the event: a server that breaks the contract, answering a
  # duration of 0 minutes, which the generated client does not check,
  # makes the card refuse the event.
  for {label, arrangement} <- [
        {"reading the event", :read_crashes},
        {"drawing the card", :card_crashes}
      ] do
    test "says privately that the card could not open, logs the crash and ends refused as crashed, when #{label} crashes" do
      interaction = button_interaction(@custom_id)
      expected_edit = %{content: SetupCard.open_failure(:crashed)}

      expected_line =
        "[error] Opening the setup card of the button interaction 1300000000000000002 crashed: "

      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert log =~ expected_line
      refute log =~ "bad port"
      assert ended == {:refused, :crashed}
    end
  end

  # For example once the interaction's token has expired, 15 minutes after
  # the click.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not edit the private reply of the button interaction 1300000000000000002 " <>
        "that opens the setup card: "

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the member may have been shown the
  # card, which the line must not hide behind a crash.
  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 that opens the setup card crashed, so whether Discord got it is " <>
        "unknown: ** (exit) time out"

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  defp arrange(:event_not_found),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :not_found} end)

  defp arrange(:server_unavailable),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :unavailable} end)

  defp arrange(:server_rejects),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp arrange(:read_crashes),
    do:
      stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
        raise ArgumentError, "bad port"
      end)

  defp arrange(:card_crashes) do
    unwritable = %{event() | date_poll: %{event().date_poll | duration_minutes: 0}}
    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:ok, unwritable} end)
  end

  # Picking a date with its date poll closed, days after the event was
  # drafted: the organizers are told to pick the date from the card.
  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      discord_server_id: "1100000000000000001",
      forum_post: %EventForumPost{
        forum_channel_id: "1578694137836732426",
        post_id: "1578694137836750001"
      },
      organizers: [organizer(@drafter_id), organizer(@person_id)],
      date_poll: %DatePoll{
        date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
        status: "closed",
        deadline_at: ~U[2099-06-10 16:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        options: [
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd11",
            starts_at: ~U[2099-06-13 16:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          },
          %{
            option_id: "0193f1a2-7b3c-7def-8123-456789abcd12",
            starts_at: ~U[2099-06-14 16:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          }
        ]
      }
    }
  end

  defp draft(starts_at),
    do: %{
      event()
      | status: "draft",
        mode: :fixed_date,
        forum_post: nil,
        date_poll: nil,
        schedule: %EventSchedule{
          starts_at: starts_at,
          ends_at: DateTime.add(starts_at, 3, :hour),
          time_zone: "Europe/Paris",
          duration_minutes: 180
        }
    }

  defp organizer(person_id),
    do: %EventOrganizer{
      person_id: person_id,
      display_name: "Ada",
      discord_user_id: "80351110224678912"
    }
end
