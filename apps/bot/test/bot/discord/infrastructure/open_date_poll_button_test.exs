defmodule Bot.Discord.Infrastructure.OpenDatePollButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_global
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @user_id "80351110224678912"
  @guild_id "1100000000000000001"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id ->
      {:ok, %{time_zone: "America/New_York", forum_channel?: true}}
    end)

    stub(Bot.ServerMock, :get_date_poll_briefly, fn @event_id -> {:error, :no_poll} end)

    stub_guild_without_admin_rights()
  end

  # Discord opens a form only as the click's first answer (interaction
  # response type 9), within its 3 seconds: the event is read before that,
  # for its tentative date, the first date option the organizer is
  # offered, and the Person is resolved only after.
  test "opens the Open date poll form tied to the event, its tentative date the first line of Options, and ends the click done" do
    interaction = button_interaction("open_date_poll:#{@event_id}")
    test_pid = self()

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, event(tentative())} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{
                       type: 9,
                       data:
                         %{custom_id: "open_date_poll:" <> @event_id, title: "Open date poll"} =
                           form
                     }}

    assert {input_values(form), ended} ==
             {%{
                "options" => "2026-12-12 19:00",
                "duration" => "2h30",
                "time_zone" => "Europe/Paris"
              }, :done}
  end

  test "prefills Time zone alone, with the zone the server suggests, for an event with no date" do
    interaction = button_interaction("open_date_poll:#{@event_id}")
    test_pid = self()

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, event(nil)} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {_ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, %{type: 9, data: form}}
    assert input_values(form) == %{"time_zone" => "America/New_York"}
  end

  # The group votes again on other dates: the event has no date any more,
  # and the new poll takes the duration and time zone of the one closed,
  # whatever zone the server suggests, its options and deadline left to
  # type.
  test "prefills Duration and Time zone from the closed date poll of an event picking a date, its options left to type" do
    interaction = button_interaction("open_date_poll:#{@event_id}")
    test_pid = self()
    picking_a_date = %{event(nil) | status: "picking_a_date"}

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, picking_a_date} end)
    expect(Bot.ServerMock, :get_date_poll_briefly, fn @event_id -> {:ok, closed_poll()} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, %{type: 9, data: form}}

    assert {input_values(form), ended} ==
             {%{"duration" => "4h", "time_zone" => "Europe/Lisbon"}, :done}
  end

  # The closed poll's zone may not be the member's: the one the server
  # suggests would pass for it, and shift every date option.
  for {label, poll_read} <- [{"fails", :fails}, {"crashes", :crashes}] do
    test "leaves Time zone empty when the read of the date poll #{label} and the event has no date" do
      interaction = button_interaction("open_date_poll:#{@event_id}")
      test_pid = self()
      picking_a_date = %{event(nil) | status: "picking_a_date"}
      poll_read = unquote(poll_read)

      stub(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, picking_a_date} end)
      stub(Bot.ServerMock, :get_date_poll_briefly, fn @event_id -> failed_read(poll_read) end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, %{type: 9, data: form}}
      assert {input_values(form), ended} == {%{}, :done}
    end
  end

  # An event's tentative date has its own zone, whatever its poll's read
  # answers.
  test "prefills the tentative date when the read of the date poll fails" do
    interaction = button_interaction("open_date_poll:#{@event_id}")
    test_pid = self()

    stub(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, event(tentative())} end)
    stub(Bot.ServerMock, :get_date_poll_briefly, fn @event_id -> failed_read(:fails) end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {_ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, %{type: 9, data: form}}
    assert input_values(form)["time_zone"] == "Europe/Paris"
  end

  # The form is the click's first answer, due within Discord's 3 seconds:
  # the poll is read beside the event and the defaults, under the same one
  # wait, never after them.
  test "waits for the date poll, the event and the server's defaults in one wait" do
    interaction = button_interaction("open_date_poll:#{@event_id}")
    read_wait = 2_000
    reads = 3
    test_pid = self()

    yield_many = fn tasks, timeout ->
      send(test_pid, {:yielded, length(tasks), timeout})
      Task.yield_many(tasks, :infinity)
    end

    previous = Application.fetch_env!(:bot, :date_prefill)
    Application.put_env(:bot, :date_prefill, read_wait: read_wait, yield_many: yield_many)
    on_exit(fn -> Application.put_env(:bot, :date_prefill, previous) end)
    stub(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, event(nil)} end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:yielded, ^reads, ^read_wait}
    refute_received {:yielded, _reads, _timeout}
    assert ended == :done
  end

  # No read keeps the organizer from the form: the server checks the
  # submission whatever the form held. Try again under a refusal is this
  # button too, clicked when the server may be the reason.
  test "opens the form empty when neither the event, its date poll nor the server's defaults can be read" do
    interaction = button_interaction("open_date_poll:#{@event_id}")
    test_pid = self()

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:error, :unavailable} end)
    expect(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id -> {:error, :timeout} end)
    expect(Bot.ServerMock, :get_date_poll_briefly, fn @event_id -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, %{type: 9, data: form}}
    assert {input_values(form), ended} == {%{}, :done}
  end

  # Try again, under a refused submission, opens the form with what the
  # refusal shows was entered, read from the message the button is on:
  # nothing is read from the server, and nothing typed is lost.
  test "opens the form from Try again with what the refusal shows was entered, reading nothing from the server" do
    typed = %{
      "options" => "2027-07-03 19:30\n2027-07-04 14:00",
      "duration" => "a while",
      "time_zone" => "Europe/Lisbon",
      "deadline" => "2027-06-26 20:00"
    }

    refusal =
      as_handed_back(%{
        content: DatePollForm.failure(:invalid_duration),
        embeds: [
          DatePollForm.entered(:invalid_duration, typed, %{"settings" => ["bump_every_day"]})
        ]
      })

    interaction = %{
      button_interaction("open_date_poll_again:#{@event_id}")
      | message: refusal
    }

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{type: 9, data: %{custom_id: "open_date_poll:" <> @event_id} = form}}

    assert {input_values(form), List.last(form.components).component.options, ended} ==
             {typed,
              [
                %{value: "bump_every_day", label: "Bump every day", default: true},
                %{value: "auto_accept", label: "Auto-accept the clear leader", default: false}
              ], :done}
  end

  # A refusal that shows nothing entered, as one of a form the bot could
  # not read, opens the form as Open date poll does.
  test "opens the form from Try again as Open date poll does when the refusal shows nothing entered" do
    refusal = as_handed_back(%{content: DatePollForm.failure(:crashed), embeds: []})

    interaction = %{
      button_interaction("open_date_poll_again:#{@event_id}")
      | message: refusal
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, event(tentative())} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {_ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, %{type: 9, data: form}}
    assert input_values(form)["options"] == "2026-12-12 19:00"
  end

  defp failed_read(:fails), do: {:error, :unavailable}
  defp failed_read(:crashes), do: raise("the read of the date poll crashed")

  # Closed by its deadline, 20:00 in Lisbon, its bumps posted every day.
  defp closed_poll do
    %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "closed",
      deadline_at: ~U[2027-06-26 19:00:00Z],
      duration_minutes: 240,
      time_zone: "Europe/Lisbon",
      bump_every_day: true,
      options: [
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd11",
          starts_at: ~U[2027-07-03 18:30:00Z],
          yes_count: 0,
          if_needed_count: 0
        }
      ]
    }
  end

  # 19:00 in Paris is 18:00 UTC in December.
  defp tentative do
    %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 20:30:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 150,
      tentative: true
    }
  end

  defp event(schedule) do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "",
      status: "gauging_interest",
      mode: :call_for_interest,
      schedule: schedule
    }
  end

  # What each text input of the form is prefilled with, by its custom ID;
  # one left empty has no value.
  defp input_values(form) do
    for %{component: %{value: value} = input} <- form.components,
        into: %{},
        do: {input.custom_id, value}
  end
end
