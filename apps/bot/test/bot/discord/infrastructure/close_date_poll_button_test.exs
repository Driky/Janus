defmodule Bot.Discord.Infrastructure.CloseDatePollButtonTest do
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
  @date_poll_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @custom_id "close_date_poll:#{@event_id}:#{@date_poll_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The click updates the card it sits on (a deferred update, type 6). The
  # server answers the poll, not the event, so the event is read again for
  # the card: still picking a date, its poll closed, with Open date poll in
  # Close poll's place, six buttons over two rows.
  test "closes the poll for the Person who clicked, redraws the setup card with the poll closed and Open date poll in Close poll's place, and ends done" do
    expected_poll_field = %{name: "Date poll", value: "Closed: the organizers pick the date."}

    expected_labels = [
      ["Refresh", "Set date", "Pick date", "Open date poll", "Set place"],
      ["Cancel event"]
    ]

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :close_date_poll, fn @event_id, @date_poll_id, @person_id ->
      {:ok, poll("closed")}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking_a_date()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> click() end)

    assert_received {:acknowledged, %{type: 6}}

    assert_received {:edited, %{embeds: [%{fields: fields}], components: rows}}
    labels = for row <- rows, do: Enum.map(row.components, & &1.label)

    assert {expected_poll_field in fields, labels, ended} == {true, expected_labels, :done}
  end

  # The poll is closed whatever this read answers: the organizer is told
  # so, and to refresh the card.
  test "says privately the poll is closed and to refresh the card when the event cannot be read again, and ends done" do
    expected_message = %{
      content:
        "The date poll is closed, but the bot could not redraw this card. Refresh it to see " <>
          "where the event stands.",
      flags: 64
    }

    expect(Bot.ServerMock, :close_date_poll, fn @event_id, _date_poll_id, _person_id ->
      {:ok, poll("closed")}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :unavailable} end)
    follow_up_to_the_test()

    {ended, _log} = with_interaction_log(fn -> click() end)

    assert_received {:followed_up, ^expected_message}
    assert ended == :done
  end

  # The card stays as it was, still true. A close whose answer was lost may
  # have closed the poll, so that reply claims neither.
  for {reason, content} <- [
        {:not_found, "Could not close the date poll: this event is no longer available to you."},
        {:not_an_organizer,
         "Could not close the date poll: only the event's organizers can close it."},
        {:not_published, "Could not close the date poll: the event is a draft, which has none."},
        {:no_poll, "Could not close the date poll: none was ever opened on this event."},
        {:poll_changed,
         "Could not close the date poll: another one was opened since this card was drawn. " <>
           "Refresh this card to see where it stands. If the card still offers Close poll, " <>
           "that closes the new one."},
        {:unavailable,
         "Could not confirm that the date poll closed: the server could not be reached or " <>
           "failed. Refresh this card in a moment, and click Close poll again if it still " <>
           "offers it."},
        {:rejected,
         "Could not close the date poll: the server refused. Ask whoever runs the bot, " <>
           "whose log says why."}
      ] do
    test "says privately why the poll was not closed when the server answers #{reason}, leaving the card, and ends refused" do
      expected_message = %{content: unquote(content), flags: 64}

      expect(Bot.ServerMock, :close_date_poll, fn @event_id, _date_poll_id, _person_id ->
        {:error, unquote(reason)}
      end)

      follow_up_to_the_test()

      {ended, _log} = with_interaction_log(fn -> click() end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # Without the Person, no poll can be closed for them, and the server is
  # not asked: an unresolved Person is the server's failure, and a
  # resolution that crashed the bot's.
  for {label, resolution, reason} <- [
        {"the server could not resolve", {:error, :timeout}, :unavailable},
        {"the resolution crashed in the bot for", :crash, :crashed}
      ] do
    test "says privately the close is not confirmed when #{label} the Person, and ends refused" do
      resolution = unquote(Macro.escape(resolution))
      stub(Bot.ServerMock, :resolve_person, fn _member -> resolve(resolution) end)
      follow_up_to_the_test()

      {ended, _log} = with_interaction_log(fn -> click() end)

      assert_received {:followed_up,
                       %{content: "Could not confirm that the date poll closed: " <> _}}

      assert ended == {:refused, unquote(reason)}
    end
  end

  # A crash after the server was asked: whether the poll closed is unknown,
  # so the reply sends the organizer to the card. The log names the click.
  test "says privately the close is not confirmed, logs the crash naming the click, and ends refused as crashed, when closing crashes" do
    expected_message = %{
      content:
        "Could not confirm that the date poll closed: something went wrong in the bot. " <>
          "Refresh this card, and click Close poll again if it still offers it. If it happens " <>
          "again, ask whoever runs the bot.",
      flags: 64
    }

    expected_line =
      "[error] Closing the date poll of the event of the button interaction " <>
        "1300000000000000002 crashed: "

    stub(Bot.ServerMock, :close_date_poll, fn _event_id, _date_poll_id, _person_id ->
      raise "bad port"
    end)

    follow_up_to_the_test()

    {ended, log} = with_interaction_log(fn -> click() end)

    assert_received {:followed_up, ^expected_message}
    assert {log =~ expected_line, ended} == {true, {:refused, :crashed}}
  end

  defp click, do: @custom_id |> button_interaction() |> ButtonRouter.route()

  defp follow_up_to_the_test do
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)
  end

  defp resolve(:crash), do: raise("resolving crashed")
  defp resolve(failure), do: failure

  # 18:00 in Paris is 16:00 UTC in June.
  defp poll(status) do
    %DatePoll{
      date_poll_id: @date_poll_id,
      status: status,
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
  end

  # The call for interest once its poll is closed with no date chosen.
  defp picking_a_date do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: poll("closed")
    }
  end
end
