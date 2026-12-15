defmodule Bot.Discord.Infrastructure.PickDateSelectTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.MessageAsReceived
  alias Bot.Discord.Infrastructure.SelectRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @sunday_id "0193f1a2-7b3c-7def-8123-456789abcd03"
  @custom_id "pick_date_option:#{@event_id}"

  # The dropdown is a message of its own, so the setup card it was opened
  # from may be gone by the time of the pick.
  @way_back "If the card is gone, click Details on the event's post, then Setup card, to open it again."

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The pick's interaction edits only the dropdown's own message, so that
  # message becomes the setup card of the event the server answered: its
  # date set, so Reschedule takes Set date's place and nothing is left to
  # pick. The pick is acknowledged with an update that draws the dropdown
  # again as handed back, so a refused option can be picked again.
  test "picks the date option for the Person who picked it, draws the setup card of the scheduled event in place of the dropdown, and ends done" do
    interaction = pick_interaction()
    expected_acknowledgement = %{type: 7, data: MessageAsReceived.data(interaction.message)}
    expected_labels = ["Refresh", "Reschedule", "Set place", "Cancel event"]
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :pick_date, fn @event_id, @sunday_id, @person_id ->
      {:ok, scheduled()}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}

    # The text above the dropdown goes: the message is the card alone.
    assert_received {:edited,
                     %{content: "", embeds: [%{footer: footer}], components: [%{components: row}]}}

    assert {footer.text, Enum.map(row, & &1.label), ended} ==
             {"Status: scheduled.", expected_labels, :done}
  end

  # The dropdown stays as it was. A pick whose answer was lost may have set
  # the date, so that reply claims neither.
  for {reason, content} <- [
        {:option_passed,
         "Could not pick the date: the start of that date option has passed. Pick another one, " <>
           "open a new date poll, or use Set date."},
        {:poll_changed,
         "Could not pick the date: the date poll changed since these date options were drawn. " <>
           "Click Pick date on the setup card again to pick from the new one. " <> @way_back},
        {:not_an_organizer, "Could not pick the date: only the event's organizers can pick it."},
        {:no_poll,
         "Could not pick the date: the event has no date poll. Open one, or use Set date."},
        {:not_published,
         "Could not pick the date: the event is a draft, which has no date poll."},
        {:already_scheduled,
         "Could not pick the date: the event is scheduled already, its date fixed. Refresh the " <>
           "setup card to see it. " <> @way_back},
        {:already_took_place, "Could not pick the date: the event already took place."},
        {:already_cancelled, "Could not pick the date: the event is cancelled."},
        {:not_found, "Could not pick the date: this event is no longer available to you."},
        {:unavailable,
         "Could not confirm that the date was picked: the server could not be reached or " <>
           "failed. Refresh the setup card in a moment, and if it shows no date, pick again. " <>
           @way_back},
        {:rejected,
         "Could not pick the date: the server refused. Ask whoever runs the bot, whose log " <>
           "says why."}
      ] do
    test "says privately why the date was not picked when the server answers #{reason}, leaving the dropdown, and ends refused" do
      expected_message = %{content: unquote(content), flags: 64}

      expect(Bot.ServerMock, :pick_date, fn @event_id, @sunday_id, @person_id ->
        {:error, unquote(reason)}
      end)

      follow_up_to_the_test()

      {ended, _log} = with_interaction_log(fn -> SelectRouter.route(pick_interaction()) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # Without the Person, no date can be picked for them, and the server is
  # not asked: an unresolved Person is the server's failure, and a
  # resolution that crashed the bot's.
  for {label, resolution, reason} <- [
        {"the server could not resolve", {:error, :timeout}, :unavailable},
        {"the resolution crashed in the bot for", :crash, :crashed}
      ] do
    test "says privately the pick is not confirmed when #{label} the Person, and ends refused" do
      resolution = unquote(Macro.escape(resolution))
      stub(Bot.ServerMock, :resolve_person, fn _member -> resolve(resolution) end)
      follow_up_to_the_test()

      {ended, _log} = with_interaction_log(fn -> SelectRouter.route(pick_interaction()) end)

      assert_received {:followed_up,
                       %{content: "Could not confirm that the date was picked: " <> _}}

      assert ended == {:refused, unquote(reason)}
    end
  end

  # A crash after the server was asked: whether the date was picked is
  # unknown, so the reply sends the organizer to the card. The log names
  # the interaction as the dropdown's it is.
  test "says privately the pick is not confirmed, logs the crash naming the dropdown interaction, and ends refused as crashed, when picking crashes" do
    expected_message = %{
      content:
        "Could not confirm that the date was picked: something went wrong in the bot. Refresh " <>
          "the setup card, and if it shows no date, pick again. If it happens again, ask " <>
          "whoever runs the bot. " <> @way_back,
      flags: 64
    }

    expected_line =
      "[error] Picking the date of the event of the dropdown interaction " <>
        "1300000000000000012 crashed: "

    stub(Bot.ServerMock, :pick_date, fn _event_id, _option_id, _person_id -> raise "bad port" end)
    follow_up_to_the_test()

    {ended, log} = with_interaction_log(fn -> SelectRouter.route(pick_interaction()) end)

    assert_received {:followed_up, ^expected_message}
    assert {log =~ expected_line, ended} == {true, {:refused, :crashed}}
  end

  # The date is picked whatever the drawing does. A status that is no text
  # crashes it.
  test "says privately the date is picked and to refresh the setup card when the card cannot be drawn, and ends done" do
    expected_message = %{
      content:
        "The date is picked, but the bot could not draw the setup card here. Refresh the " <>
          "setup card to see the date. " <> @way_back,
      flags: 64
    }

    stub(Bot.ServerMock, :pick_date, fn _event_id, _option_id, _person_id ->
      {:ok, %{scheduled() | status: :scheduled}}
    end)

    follow_up_to_the_test()

    {ended, _log} = with_interaction_log(fn -> SelectRouter.route(pick_interaction()) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == :done
  end

  # The message picked from is the dropdown's, as the click on Pick date
  # drew it.
  defp pick_interaction do
    message =
      as_handed_back(%{
        content: "Pick the date of Picnic by the lake.",
        embeds: [],
        components: [
          %{
            type: 1,
            components: [
              %{
                type: 3,
                custom_id: @custom_id,
                placeholder: "Pick the date",
                min_values: 1,
                max_values: 1,
                options: [
                  %{
                    label: "Sun 14 Jun 2099, 18:00",
                    description: "Europe/Paris · nobody yet",
                    value: @sunday_id
                  }
                ]
              }
            ]
          }
        ]
      })

    %{select_interaction(@custom_id, [@sunday_id]) | message: message}
  end

  defp follow_up_to_the_test do
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)
  end

  defp resolve(:crash), do: raise("resolving crashed")
  defp resolve(failure), do: failure

  defp scheduled do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :call_for_interest,
      schedule: %EventSchedule{
        starts_at: ~U[2099-06-14 16:00:00Z],
        ends_at: ~U[2099-06-14 19:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris"
      }
    }
  end
end
