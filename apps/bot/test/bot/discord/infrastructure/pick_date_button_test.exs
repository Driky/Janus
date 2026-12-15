defmodule Bot.Discord.Infrastructure.PickDateButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @saturday_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @sunday_id "0193f1a2-7b3c-7def-8123-456789abcd03"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # Picking fixes the date for good, so the click picks nothing: it is
  # answered privately (a deferred private reply, type 5, flag 64), then
  # the reply offers the date options, one to pick (a string select, type
  # 3). 18:00 in Paris is 16:00 UTC in June.
  test "answers privately with a dropdown of the date options, each with its start and its tally, and ends done" do
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}

    expected_edit = %{
      content:
        "Pick the date of Picnic by the lake. It is set for good, the date poll closes, and " <>
          "everyone Interested is asked to confirm they come.",
      components: [
        %{
          type: 1,
          components: [
            %{
              type: 3,
              custom_id: "pick_date_option:#{@event_id}",
              placeholder: "Pick the date",
              min_values: 1,
              max_values: 1,
              options: [
                %{
                  label: "Sat 13 Jun 2099, 18:00",
                  description: "Europe/Paris · 3 yes · 1 if needed · leads",
                  value: @saturday_id
                },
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
    }

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking_a_date()} end)
    edit_to_the_test()

    {ended, _log} = with_interaction_log(fn -> click() end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # A setup card drawn before the event moved on still shows the button:
  # the event just read says there is nothing to pick from, so the reply
  # says why rather than offer a dropdown.
  for {reason, changes, content} <- [
        {:every_option_passed, %{date_poll: :every_option_passed},
         "Could not offer the date options: the start of every one of them has passed. Open a " <>
           "new date poll, or use Set date."},
        {:no_poll, %{status: "gauging_interest", date_poll: nil},
         "Could not offer the date options: the event has no date poll. Open one, or use Set " <>
           "date."},
        {:not_published, %{status: "draft", date_poll: nil},
         "Could not offer the date options: the event is a draft, which has no date poll."},
        {:already_scheduled, %{status: "scheduled", date_poll: nil},
         "Could not offer the date options: the event is scheduled already, its date fixed. " <>
           "Refresh the setup card to see it. If the card is gone, click Details on the event's " <>
           "post, then Setup card, to open it again."},
        {:already_took_place, %{status: "took_place", date_poll: nil},
         "Could not offer the date options: the event already took place."},
        {:already_cancelled, %{status: "cancelled", date_poll: nil},
         "Could not offer the date options: the event is cancelled."}
      ] do
    test "says privately why there is nothing to pick from, offering no dropdown, and ends refused: #{reason}" do
      expected_edit = %{content: unquote(content)}
      event = changed(unquote(Macro.escape(changes)))

      expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, event} end)
      edit_to_the_test()

      {ended, _log} = with_interaction_log(fn -> click() end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # Nothing is picked by this click, so clicking again is safe.
  for {label, arrangement, reason, content} <- [
        {"the server finds no event the Person may see", {:server, :not_found}, :not_found,
         "Could not offer the date options: this event is no longer available to you."},
        {"the server is unavailable", {:server, :unavailable}, :unavailable,
         "Could not offer the date options: the server could not be reached or failed. Try " <>
           "again in a moment."},
        {"the server refuses", {:server, :rejected}, :rejected,
         "Could not offer the date options: the server refused. Ask whoever runs the bot, " <>
           "whose log says why."},
        {"the Person could not be resolved", :person_unresolved, :unavailable,
         "Could not offer the date options: the server could not be reached or failed. Try " <>
           "again in a moment."},
        {"resolving the Person crashed", :resolution_crashed, :crashed,
         "Could not offer the date options: something went wrong in the bot. Try again, and " <>
           "if it happens again, ask whoever runs the bot."}
      ] do
    test "says privately that it could not offer the date options, and ends refused, when #{label}" do
      expected_edit = %{content: unquote(content)}

      arrange(unquote(Macro.escape(arrangement)))
      edit_to_the_test()

      {ended, _log} = with_interaction_log(fn -> click() end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer.
  test "says privately that it could not offer the date options, logs the crash and ends refused as crashed, when reading crashes" do
    expected_line =
      "[error] Offering the date options of the button interaction 1300000000000000002 crashed: "

    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id ->
      raise ArgumentError, "bad port"
    end)

    edit_to_the_test()

    {ended, log} = with_interaction_log(fn -> click() end)

    assert_received {:edited, %{content: "Could not offer the date options: something went" <> _}}

    assert {log =~ expected_line, log =~ "bad port", ended} ==
             {true, false, {:refused, :crashed}}
  end

  # For example once the interaction's token has expired: the member sees
  # the private reply still thinking, and nothing was picked.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    expected_line =
      "[error] Could not edit the private reply of the button interaction " <>
        "1300000000000000002 that offers the date options: "

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking_a_date()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> click() end)

    assert {log =~ expected_line, ended} == {true, {:answer_failed, :done}}
  end

  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 that offers the date options crashed, so whether Discord got it " <>
        "is unknown: ** (exit) time out"

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking_a_date()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> click() end)

    assert {log =~ expected_line, ended} == {true, {:answer_unknown, :done}}
  end

  defp click, do: "pick_date:#{@event_id}" |> button_interaction() |> ButtonRouter.route()

  defp edit_to_the_test do
    test_pid = self()

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)
  end

  defp arrange({:server, reason}),
    do: stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:error, reason} end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)

  defp changed(%{date_poll: :every_option_passed}) do
    event = picking_a_date()

    passed =
      for option <- event.date_poll.options, do: %{option | starts_at: ~U[2020-06-13 16:00:00Z]}

    %{event | date_poll: %{event.date_poll | options: passed}}
  end

  defp changed(changes), do: struct!(picking_a_date(), changes)

  defp picking_a_date do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: %DatePoll{
        date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
        status: "open",
        deadline_at: ~U[2099-06-10 16:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        leader: {:clear_leader, @saturday_id},
        options: [
          %{
            option_id: @saturday_id,
            starts_at: ~U[2099-06-13 16:00:00Z],
            yes_count: 3,
            if_needed_count: 1
          },
          %{
            option_id: @sunday_id,
            starts_at: ~U[2099-06-14 16:00:00Z],
            yes_count: 0,
            if_needed_count: 0
          }
        ]
      }
    }
  end
end
