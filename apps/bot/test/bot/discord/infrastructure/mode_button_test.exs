defmodule Bot.Discord.Infrastructure.ModeButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @user_id "80351110224678912"
  @guild_id "1100000000000000001"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # Discord opens a form only as the click's first answer (interaction
  # response type 9), within its 3 seconds, so the zone the server suggests
  # is read before that, and the Person is resolved only after.
  test "the Fixed date button opens the fixed date form, its zone prefilled with the one the server suggests, and ends the click done" do
    interaction = button_interaction("draft_event")
    time_zone = "America/New_York"
    test_pid = self()

    expect(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id ->
      {:ok, %{time_zone: time_zone, forum_channel?: true}}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{type: 9, data: %{custom_id: "draft_event", title: "New event"} = form}}

    assert time_zone_input(form).value == time_zone
    assert ended == :done
  end

  # A call for interest's date is optional, but its zone is prefilled all
  # the same, for a tentative date.
  test "the Call for interest button opens the call for interest form, its zone prefilled with the one the server suggests, and ends the click done" do
    interaction = button_interaction("draft_call_for_interest")
    time_zone = "America/New_York"
    test_pid = self()

    expect(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id ->
      {:ok, %{time_zone: time_zone, forum_channel?: true}}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{
                       type: 9,
                       data:
                         %{custom_id: "draft_call_for_interest", title: "Call for interest"} =
                           form
                     }}

    assert time_zone_input(form).value == time_zone
    assert ended == :done
  end

  defp time_zone_input(form) do
    form.components
    |> Enum.flat_map(& &1.components)
    |> Enum.find(&(&1.custom_id == "time_zone"))
  end
end
