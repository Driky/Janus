defmodule Bot.Discord.Infrastructure.NewEventButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.StartHere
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

  # A form cannot say which mode the member wants before it opens, and the
  # date fields differ by mode: the click answers with the choice, seen
  # only by the member, whose buttons each open the form of their mode.
  test "answers the click privately with the choice of the event's mode, Fixed date or Call for interest, and ends it done" do
    interaction = button_interaction(StartHere.new_event_action())
    test_pid = self()

    expected_answer = %{
      type: 4,
      data: %{
        content:
          "How do you want to start your event? Fixed date: you know when it takes place. " <>
            "Call for interest: see who would come before you fix the date, with a " <>
            "tentative date or none.",
        flags: 64,
        components: [
          %{
            type: 1,
            components: [
              %{type: 2, style: 2, label: "Fixed date", custom_id: "draft_event"},
              %{
                type: 2,
                style: 2,
                label: "Call for interest",
                custom_id: "draft_call_for_interest"
              }
            ]
          }
        ]
      }
    }

    stub(Bot.ServerMock, :new_event_defaults, fn @user_id, @guild_id ->
      {:ok, %{time_zone: "America/New_York", forum_channel?: true}}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered, ^expected_answer}
    assert ended == :done
  end

  # A prefill is no reason to keep the member waiting or to fail the click:
  # the field is left empty, showing its example, and the member types a
  # zone. The server client logs a failed call; a crash is logged here.
  for {label, server_behavior} <- [
        {"suggests none", :suggests_none},
        {"cannot be asked", :times_out},
        {"crashes", :crashes}
      ] do
    test "opens the form with its zone empty when the server #{label}" do
      interaction = button_interaction(StartHere.new_event_action())
      test_pid = self()

      stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
        defaults(unquote(server_behavior))
      end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, %{type: 9, data: form}}
      refute Map.has_key?(time_zone_input(form), :value)
    end
  end

  # A crash leaves both the zone and the forum channel check unread: the
  # server still refuses a submission where there is no forum channel, and
  # the warning says the check was skipped, so such a refusal can be traced.
  test "logs that the form opened with no time zone and without checking for a forum channel when reading the defaults crashes" do
    interaction = button_interaction(StartHere.new_event_action())

    expected_line =
      "[warning] Opened the form of interaction #{interaction.id} with no time zone and " <>
        "without checking that the Discord server has a forum channel: reading the " <>
        "defaults crashed: "

    stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id -> defaults(:crashes) end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    log = capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
  end

  # The Start here post is posted once a forum is set up, but the server is
  # the authority: should it say the Discord server has no forum channel,
  # the click answers as /event new does, rather than open a form the
  # server would refuse.
  test "answers privately that a Discord server admin must run /setup first when the server says the Discord server has no forum channel" do
    interaction = button_interaction(StartHere.new_event_action())
    expected_answer = %{type: 4, data: %{content: DraftEventReply.no_forum_channel(), flags: 64}}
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

  defp defaults(:suggests_none), do: {:ok, %{time_zone: nil, forum_channel?: true}}
  defp defaults(:times_out), do: {:error, :timeout}
  defp defaults(:crashes), do: raise(ArgumentError, "bad port")

  defp time_zone_input(form) do
    form.components
    |> Enum.flat_map(& &1.components)
    |> Enum.find(&(&1.custom_id == "time_zone"))
  end
end
