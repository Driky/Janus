defmodule Bot.Discord.Infrastructure.SetDateButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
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
