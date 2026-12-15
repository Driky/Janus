defmodule Bot.Discord.Infrastructure.ButtonRouterTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Nostrum.Error.ApiError

  setup :set_mox_private
  setup :verify_on_exit!

  # Nothing but the custom ID on the message decides the route, so a button
  # posted before a restart reaches the same handler after it. The handlers
  # report their calls by message: the handling catches whatever a handler
  # raises, so an assertion inside one would go unseen.
  test "routes a click to its action's handler, with the event ID from the custom ID" do
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    custom_id = "interested:0193f1a2-7b3c-7def-8123-456789abcdef"

    routes = %{
      "interested" => {Bot.ButtonHandlerMock, :event},
      "not_interested" => {Bot.OtherButtonHandlerMock, :event}
    }

    {:ok, expected_button_id} = ButtonId.new("interested", event_id)
    interaction = button_interaction(custom_id)
    test_pid = self()

    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :not_under_test} end)

    stub(Bot.ButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
      {:answer_later, %{type: 6}}
    end)

    stub(Bot.ButtonHandlerMock, :handle, fn received_interaction, button_id, _resolution ->
      send(test_pid, {:handled, received_interaction, button_id})
      :ok
    end)

    stub(Bot.OtherButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
      {:answer_later, %{type: 6}}
    end)

    stub(Bot.OtherButtonHandlerMock, :handle, fn received_interaction, button_id, _resolution ->
      send(test_pid, {:other_handled, received_interaction, button_id})
      :ok
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert_received {:handled, ^interaction, ^expected_button_id}
    refute_received {:other_handled, _interaction, _button_id}
  end

  # Going and Can't make it drawn for a scheduled event's date carry its
  # number; those posted before the number existed, and those of an event
  # not scheduled, carry none, and still reach the handler.
  for {label, custom_id, schedule_event_version} <- [
        {"with the number of a date", "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef:5",
         5},
        {"with none", "confirm_attendance:0193f1a2-7b3c-7def-8123-456789abcdef", nil}
      ] do
    test "routes a click on a button drawn for a date to its action's handler, #{label}" do
      event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
      routes = %{"confirm_attendance" => {Bot.ButtonHandlerMock, :event_and_date}}
      interaction = button_interaction(unquote(custom_id))
      test_pid = self()

      stub_guild_without_admin_rights()
      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
      stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :not_under_test} end)

      stub(Bot.ButtonHandlerMock, :acknowledgement, fn _interaction, _button_id ->
        {:answer_later, %{type: 6}}
      end)

      stub(Bot.ButtonHandlerMock, :handle, fn _interaction, button_id, _resolution ->
        send(
          test_pid,
          {:handled, ButtonId.event_id(button_id), ButtonId.schedule_event_version(button_id)}
        )

        :ok
      end)

      capture_interaction_log(fn -> ButtonRouter.route(interaction, routes) end)

      assert_received {:handled, ^event_id, unquote(schedule_event_version)}
    end
  end

  # A button whose action was retired, or a custom ID the bot never made.
  # Discord shows "This interaction failed" for a click left unanswered for
  # 3 seconds, so the member who clicked is told, privately, instead.
  for {label, custom_id, reason} <- [
        {"an action with no route", "rsvp", :unknown_action},
        {"an action that is not lowercase snake case", "Ping", :invalid_action},
        {"an event ID that is not a UUID", "interested:42", :invalid_event_id},
        {"a third segment", "interested:0193f1a2-7b3c-7def-8123-456789abcdef:extra", :malformed}
      ] do
    @tag :capture_log
    test "answers privately that the button no longer works, and ends the click refused: #{label}" do
      custom_id = unquote(custom_id)

      routes = %{
        "interested" => {Bot.ButtonHandlerMock, :event},
        "ping" => {Bot.ButtonHandlerMock, :no_event}
      }

      interaction = button_interaction(custom_id)

      expected_response = %{
        type: 4,
        data: %{content: "This button no longer works.", flags: 64}
      }

      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
        send(test_pid, {:answered, received, response})
        {:ok}
      end)

      expect(Bot.ButtonHandlerMock, :acknowledgement, 0, fn _interaction, _button_id ->
        {:answer_later, %{}}
      end)

      ended = ButtonRouter.route(interaction, routes)

      assert_received {:answered, ^interaction, ^expected_response}
      assert ended == {:refused, unquote(reason)}
    end
  end

  test "logs a warning naming the interaction and the custom ID of an unknown button" do
    custom_id = "rsvp"
    routes = %{"ping" => {Bot.ButtonHandlerMock, :no_event}}
    interaction = button_interaction(custom_id)

    expected_line =
      "[warning] The button interaction 1300000000000000002 cannot be routed, so it is " <>
        ~s(answered that the button no longer works: custom ID "rsvp" \(unknown_action\).\n)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_line
  end

  # The bot never posts such a button, so its handler, which expects none,
  # must not get one: the click is refused as any unknown button is.
  test "answers that a button no longer works when its action takes no event ID but it has one" do
    custom_id = "ping:0193f1a2-7b3c-7def-8123-456789abcdef"
    routes = %{"ping" => {Bot.ButtonHandlerMock, :no_event}}
    interaction = button_interaction(custom_id)

    expected_response = %{
      type: 4,
      data: %{content: "This button no longer works.", flags: 64}
    }

    expected_fragment =
      ~s(custom ID "ping:0193f1a2-7b3c-7def-8123-456789abcdef" \(unexpected_event_id\).\n)

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
      send(test_pid, {:answered, received, response})
      {:ok}
    end)

    expect(Bot.ButtonHandlerMock, :acknowledgement, 0, fn _interaction, _button_id ->
      {:answer_later, %{}}
    end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert_received {:answered, ^interaction, ^expected_response}
    assert log =~ expected_fragment
  end

  # Only Going and Can't make it are drawn for a date: the bot never posts
  # another action with the number of a date, so its handler, which
  # expects none, must not get one.
  test "answers that a button no longer works when its action takes no number of a date but it has one" do
    custom_id = "interested:0193f1a2-7b3c-7def-8123-456789abcdef:5"
    routes = %{"interested" => {Bot.ButtonHandlerMock, :event}}
    interaction = button_interaction(custom_id)

    expected_response = %{
      type: 4,
      data: %{content: "This button no longer works.", flags: 64}
    }

    expected_fragment =
      ~s(custom ID "interested:0193f1a2-7b3c-7def-8123-456789abcdef:5" ) <>
        ~s(\(unexpected_schedule_event_version\).\n)

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
      send(test_pid, {:answered, received, response})
      {:ok}
    end)

    expect(Bot.ButtonHandlerMock, :acknowledgement, 0, fn _interaction, _button_id ->
      {:answer_later, %{}}
    end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert_received {:answered, ^interaction, ^expected_response}
    assert log =~ expected_fragment
  end

  # Close poll is always drawn for a poll, and only it is: a click that
  # names none, or a poll its action does not take, is none the bot posted,
  # and its handler must not get it.
  for {label, tie, custom_id, reason} <- [
        {"names no date poll but its action is drawn for one", :event_and_date_poll,
         "close_date_poll:0193f1a2-7b3c-7def-8123-456789abcdef", :missing_date_poll_id},
        {"has the number of a date but its action is drawn for a date poll", :event_and_date_poll,
         "close_date_poll:0193f1a2-7b3c-7def-8123-456789abcdef:5",
         :unexpected_schedule_event_version},
        {"names a date poll but its action is tied to an event alone", :event,
         "close_date_poll:0193f1a2-7b3c-7def-8123-456789abcdef:0193f1a2-7b3c-7def-8123-456789abcd01",
         :unexpected_date_poll_id},
        {"names a date poll but its action is drawn for a date", :event_and_date,
         "close_date_poll:0193f1a2-7b3c-7def-8123-456789abcdef:0193f1a2-7b3c-7def-8123-456789abcd01",
         :unexpected_date_poll_id}
      ] do
    @tag :capture_log
    test "ends a click refused, reaching no handler, when it #{label}" do
      routes = %{"close_date_poll" => {Bot.ButtonHandlerMock, unquote(tie)}}
      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

      ended = ButtonRouter.route(button_interaction(unquote(custom_id)), routes)

      assert ended == {:refused, unquote(reason)}
    end
  end

  # The bot never posts an event's button without the event's ID, so its
  # handler, which needs one, must not be handed a click with none.
  test "answers that a button no longer works when its action takes an event ID but it has none" do
    custom_id = "interested"
    routes = %{"interested" => {Bot.ButtonHandlerMock, :event}}
    interaction = button_interaction(custom_id)

    expected_response = %{
      type: 4,
      data: %{content: "This button no longer works.", flags: 64}
    }

    expected_fragment = ~s(custom ID "interested" \(missing_event_id\).\n)

    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn received, response ->
      send(test_pid, {:answered, received, response})
      {:ok}
    end)

    expect(Bot.ButtonHandlerMock, :acknowledgement, 0, fn _interaction, _button_id ->
      {:answer_later, %{}}
    end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert_received {:answered, ^interaction, ^expected_response}
    assert log =~ expected_fragment
  end

  # Discord caps a custom ID at 100 characters, but the bot does not take the
  # gateway's word for it: a longer one must not flood the log.
  test "logs at most the first 100 characters of an overlong custom ID" do
    custom_id = String.duplicate("a", 1_000)
    routes = %{"ping" => {Bot.ButtonHandlerMock, :no_event}}
    interaction = button_interaction(custom_id)
    logged_part = String.duplicate("a", 100)
    expected_fragment = ~s(custom ID "#{logged_part}" <> ... \(malformed\).\n)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_fragment
  end

  # Discord refuses an answer that comes too late (10062 Unknown
  # interaction). The warning about the click is logged before the answer
  # is sent, so it says the answer is being given, not that it was.
  test "logs a refused answer to an unknown button and ends the click not acknowledged" do
    custom_id = "rsvp"
    routes = %{"ping" => {Bot.ButtonHandlerMock, :no_event}}
    interaction = button_interaction(custom_id)

    refusal = %ApiError{
      status_code: 404,
      response: %{code: 10_062, message: "Unknown interaction"}
    }

    expected_line =
      "[error] Could not answer the button interaction 1300000000000000002 that the " <>
        "button no longer works: #{inspect(refusal)}\n"

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      {:error, refusal}
    end)

    {ended, log} = with_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_line
    assert ended == {:not_acknowledged, :discord_call_failed}
  end

  # An exit reason can hold whatever the exiting process held, such as the
  # interaction it answered, so the log says only what kind of term it was.
  test "logs an answer to an unknown button that exits without the terms its exit reason holds" do
    custom_id = "rsvp"
    member_name = "SecretMemberName"
    routes = %{"ping" => {Bot.ButtonHandlerMock, :no_event}}
    interaction = button_interaction(custom_id)
    expected_crash = "** (exit) a tuple of 2 elements"

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
      exit({:bad_answer, %{display_name: member_name}})
    end)

    log = capture_log(fn -> ButtonRouter.route(interaction, routes) end)

    assert log =~ expected_crash
    refute log =~ member_name
  end

  # A Discord call that exits, such as a call to Nostrum's rate limiter
  # timing out during a 429 pause, or a bug that raises or throws. The
  # answer is logged as not given, as a refused one is, and the consumer's
  # task goes on.
  for {label, crash, expected_crash} <- [
        {"raises", quote(do: raise("discord bug")), "** (RuntimeError)\n"},
        {"exits", quote(do: exit(:timeout)), "** (exit) time out"},
        {"throws", quote(do: throw(:discord_bug)), "** (throw) an atom"}
      ] do
    test "logs an answer to an unknown button that #{label} as an error and ends the click not acknowledged" do
      custom_id = "rsvp"
      routes = %{"ping" => {Bot.ButtonHandlerMock, :no_event}}
      interaction = button_interaction(custom_id)

      expected_line =
        "[error] Could not answer the button interaction 1300000000000000002 that the " <>
          "button no longer works: #{unquote(expected_crash)}"

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ ->
        unquote(crash)
      end)

      log =
        capture_log(fn ->
          assert ButtonRouter.route(interaction, routes) ==
                   {:not_acknowledged, :discord_call_failed}
        end)

      assert log =~ expected_line
    end
  end
end
