defmodule Bot.Discord.Infrastructure.SetDateButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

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

    stub_guild_without_admin_rights()
  end

  # Discord opens a form only as the click's first answer (interaction
  # response type 9), within its 3 seconds: the event is read before that,
  # for its tentative date, which the organizer sets for good, and the
  # Person is resolved only after.
  test "opens the Set date form tied to the event, prefilled with its tentative date, and ends the click done" do
    interaction = button_interaction("set_date:#{@event_id}")
    test_pid = self()

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id ->
      {:ok, event(tentative_schedule())}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{
                       type: 9,
                       data: %{custom_id: "set_date:" <> @event_id, title: "Set date"} = form
                     }}

    assert {input_values(form), ended} ==
             {%{
                "start" => "2026-12-12 19:00",
                "duration" => "2h30",
                "time_zone" => "Europe/Paris"
              }, :done}
  end

  # Reschedule shares the Set date form and how it is opened: the event
  # is read for its current date, which the form opens with, under the
  # Reschedule form's custom ID.
  test "opens the Reschedule form tied to the event from Reschedule, prefilled with its current date" do
    interaction = button_interaction("reschedule:#{@event_id}")
    test_pid = self()
    scheduled = %{event(fixed_schedule()) | status: "scheduled", mode: :fixed_date}

    expect(Bot.ServerMock, :get_event_briefly, fn @event_id -> {:ok, scheduled} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{
                       type: 9,
                       data: %{custom_id: "reschedule:" <> @event_id, title: "Reschedule"} = form
                     }}

    assert {input_values(form), ended} ==
             {%{
                "start" => "2026-12-12 19:00",
                "duration" => "2h30",
                "time_zone" => "Europe/Paris"
              }, :done}
  end

  # Each read gives up at its own short timeout in the server client, but
  # one can hang past it (a connect, a pool checkout): the two reads then
  # share one wait, so the form goes out once it is over, within Discord's
  # 3 seconds, not after one wait for each read. The waiting is the
  # button's port: one call given both reads and the configured wait is
  # the shared wait, and a wait it says is over gives both reads up.
  test "waits for both reads in one wait, and opens the form once it is over when both hang" do
    interaction = button_interaction("set_date:#{@event_id}")
    read_wait = 2_000
    reads = 2
    test_pid = self()

    yield_many = fn tasks, timeout ->
      send(test_pid, {:yielded, length(tasks), timeout})
      Enum.map(tasks, &{&1, nil})
    end

    previous = Application.get_env(:bot, :set_date_form)
    Application.put_env(:bot, :set_date_form, read_wait: read_wait, yield_many: yield_many)
    on_exit(fn -> restore_env(:set_date_form, previous) end)
    stub(Bot.ServerMock, :get_event_briefly, fn @event_id -> hang() end)
    stub(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id -> hang() end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:yielded, ^reads, ^read_wait}
    refute_received {:yielded, _reads, _timeout}
    assert ended == :done
  end

  # An event with no date opens the form as the Call for interest form
  # would, with the zone the server suggests. Neither read is a reason to
  # keep the member from the form: one that fails or crashes leaves what
  # it would prefill empty, and the server still checks the submission.
  for {label, event_read, defaults_read, expected_values} <- [
        {"an event with no date", :no_date, :suggests, %{"time_zone" => "America/New_York"}},
        {"an event the bot could not read", :fails, :suggests,
         %{"time_zone" => "America/New_York"}},
        {"an event whose read crashed", :crashes, :suggests,
         %{"time_zone" => "America/New_York"}},
        {"an event with no date and no zone suggested, the read failing", :no_date, :fails, %{}},
        {"an event with no date and no zone suggested, the read crashing", :no_date, :crashes,
         %{}}
      ] do
    test "opens the Set date form for #{label}, prefilled with what could be read" do
      interaction = button_interaction("set_date:#{@event_id}")
      event_read = unquote(event_read)
      defaults_read = unquote(defaults_read)
      test_pid = self()

      stub(Bot.ServerMock, :get_event_briefly, fn @event_id -> read_event(event_read) end)

      stub(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id ->
        read_defaults(defaults_read)
      end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      {ended, _log} = with_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, %{type: 9, data: form}}
      assert {input_values(form), ended} == {unquote(Macro.escape(expected_values)), :done}
    end
  end

  # The warning of a crashed read names the form it opened without what
  # it read, Reschedule's or Set date's, never a member.
  for {action, form_title} <- [{"set_date", "Set date"}, {"reschedule", "Reschedule"}] do
    test "warns that the #{form_title} form opened without the event when reading it crashed" do
      interaction = button_interaction("#{unquote(action)}:#{@event_id}")

      expected_line =
        "Opened the #{unquote(form_title)} form of interaction #{interaction.id} without " <>
          "the event: reading it crashed"

      stub(Bot.ServerMock, :get_event_briefly, fn @event_id -> read_event(:crashes) end)

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response ->
        {:ok}
      end)

      {_ended, log} = with_log(fn -> ButtonRouter.route(interaction) end)

      assert log =~ expected_line
    end
  end

  # A read that never answers, until the button gives it up.
  defp hang do
    receive do
      :never -> nil
    end
  end

  defp restore_env(key, nil), do: Application.delete_env(:bot, key)
  defp restore_env(key, value), do: Application.put_env(:bot, key, value)

  defp read_event(:no_date), do: {:ok, event(nil)}
  defp read_event(:fails), do: {:error, :unavailable}
  defp read_event(:crashes), do: raise(ArgumentError, "bad port")

  defp read_defaults(:suggests), do: {:ok, %{time_zone: "America/New_York", forum_channel?: true}}
  defp read_defaults(:fails), do: {:error, :timeout}
  defp read_defaults(:crashes), do: raise(ArgumentError, "bad port")

  # 19:00 in Paris is 18:00 UTC in December.
  defp tentative_schedule do
    %EventSchedule{
      starts_at: ~U[2026-12-12 18:00:00Z],
      ends_at: ~U[2026-12-12 20:30:00Z],
      time_zone: "Europe/Paris",
      duration_minutes: 150,
      tentative: true
    }
  end

  defp fixed_schedule, do: %{tentative_schedule() | tentative: false}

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

  # What each field of the form is prefilled with, by its custom ID; a
  # field left empty has no value.
  defp input_values(form) do
    for row <- form.components,
        input <- row.components,
        Map.has_key?(input, :value),
        into: %{},
        do: {input.custom_id, input.value}
  end
end
