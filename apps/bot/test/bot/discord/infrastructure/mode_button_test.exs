defmodule Bot.Discord.Infrastructure.ModeButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DraftEventReply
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

  # A prefill is no reason to keep the member waiting or to fail the click:
  # the field is left empty, showing its example, and the member types a
  # zone. The server client logs a failed call; a crash is logged here.
  for action <- ["draft_event", "draft_call_for_interest"],
      {label, server_behavior} <- [
        {"suggests none", :suggests_none},
        {"cannot be asked", :times_out},
        {"crashes", :crashes}
      ] do
    test "the #{action} button opens its form with its zone empty when the server #{label}" do
      interaction = button_interaction(unquote(action))
      test_pid = self()

      stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
        defaults(unquote(server_behavior))
      end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, %{type: 9, data: %{custom_id: unquote(action)} = form}}
      refute Map.has_key?(time_zone_input(form), :value)
    end
  end

  # A crash leaves both the zone and the forum channel check unread: the
  # server still refuses a submission where there is no forum channel, and
  # the warning says the check was skipped, so such a refusal can be traced.
  test "logs that the form opened with no time zone and without checking for a forum channel when reading the defaults crashes" do
    interaction = button_interaction("draft_call_for_interest")

    expected_line =
      "[warning] Opened the form of interaction #{interaction.id} with no time zone and " <>
        "without checking that the Discord server has a forum channel: reading the " <>
        "defaults crashed: "

    stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id -> defaults(:crashes) end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
  end

  # A mode button is reached without the choice too, from a Try again or
  # an old message, and the server is the authority: should it say the
  # Discord server has no forum channel, the click answers as the choice
  # does, rather than open a form the server would refuse.
  for action <- ["draft_event", "draft_call_for_interest"] do
    test "the #{action} button answers privately that a Discord server admin must run /setup first when the server says the Discord server has no forum channel" do
      interaction = button_interaction(unquote(action))

      expected_answer = %{
        type: 4,
        data: %{content: DraftEventReply.no_forum_channel(), flags: 64}
      }

      test_pid = self()

      stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
        {:ok, %{time_zone: nil, forum_channel?: false}}
      end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, ^expected_answer}
      assert ended == {:refused, :no_forum_channel}
    end
  end

  defp defaults(:suggests_none), do: {:ok, %{time_zone: nil, forum_channel?: true}}
  defp defaults(:times_out), do: {:error, :timeout}
  defp defaults(:crashes), do: raise(ArgumentError, "bad port")

  defp time_zone_input(form) do
    form.components
    |> Enum.flat_map(& &1.components)
    |> Enum.find(&(&1.custom_id == "time_zone"))
  end
end
