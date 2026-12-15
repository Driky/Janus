defmodule Bot.Discord.Infrastructure.InteractionTablesTest do
  # Every handler the button, form and dropdown routers and the consumer
  # register is built on the enforced path: it implements its table's
  # behaviour, and the click, submission, pick or command, fed to the
  # consumer as Nostrum delivers it, reaches its
  # work only once acknowledged and once the acting Person is resolved; a
  # handler whose acknowledgement is the whole answer has no work, and the
  # Person is resolved all the same. An autocomplete, answered with its
  # choices only, resolves no Person and reaches no work. A handler
  # added to a table later is checked here too, and so is a consumer clause
  # that would take a click or a command away from its table.
  use ExUnit.Case, async: true

  import Bot.Test.Interactions
  import ExUnit.CaptureLog
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventListPage
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Infrastructure.ButtonHandler
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.CommandInvocation
  alias Bot.Discord.Infrastructure.Consumer
  alias Bot.Discord.Infrastructure.ModalHandler
  alias Bot.Discord.Infrastructure.ModalRouter
  alias Bot.Discord.Infrastructure.SelectHandler
  alias Bot.Discord.Infrastructure.SelectRouter
  alias Nostrum.Struct.ApplicationCommandInteractionDataOption
  alias Nostrum.Struct.ApplicationCommandInteractionDataResolved
  alias Nostrum.Struct.Channel
  alias Nostrum.Struct.Interaction
  alias Nostrum.Struct.WSState

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @forum_id 1_578_694_137_836_732_426

  # An ID no other test's interaction has: the test runs async, and a log
  # captured here may hold other tests' lines, so only the lines naming
  # this ID are its own.
  @interaction_id 1_300_000_000_000_000_010

  # Discord's option type for a channel, and its channel type for a forum.
  @channel_option 7
  @string_option 3
  @forum_channel 15

  # Whatever a handler does after the resolution, its Discord and server
  # calls answer, and a command carries the options it requires, so it
  # runs to its end, logging no error about its interaction; what it does
  # is its own tests'.
  setup do
    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _ -> {:ok, %{}} end)
    stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _ -> {:ok} end)

    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.ServerMock, :ping, fn -> {:ok, "pong"} end)

    stub(Bot.ServerMock, :new_event_defaults, fn _user_id, _server_id ->
      {:ok, %{time_zone: nil, forum_channel?: true}}
    end)

    stub(Bot.ServerMock, :draft_again_defaults, fn _user_id, _event_id ->
      {:ok,
       %{
         title: "Picnic by the lake",
         description: "",
         mode: :fixed_date,
         duration_minutes: 180,
         time_zone: "Europe/Paris"
       }}
    end)

    stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, event()} end)
    stub(Bot.ServerMock, :get_event, fn _event_id, _person_id -> {:ok, event()} end)
    stub(Bot.ServerMock, :get_event_briefly, fn _event_id -> {:ok, event()} end)
    stub(Bot.ServerMock, :get_date_poll_briefly, fn _event_id -> {:error, :no_poll} end)
    stub(Bot.ServerMock, :publish_event, fn _event_id, _request -> {:ok, event()} end)
    stub(Bot.ServerMock, :cancel_event, fn _event_id, _request -> {:ok, event()} end)
    stub(Bot.ServerMock, :set_place, fn _event_id, _request -> {:ok, event()} end)
    stub(Bot.ServerMock, :set_date, fn _event_id, _request -> {:ok, event()} end)
    stub(Bot.ServerMock, :declare_interest, fn _event_id, _person_id -> :ok end)
    stub(Bot.ServerMock, :confirm_attendance, fn _event_id, _person_id, _drawn_for -> :ok end)
    stub(Bot.ServerMock, :decline_participation, fn _event_id, _person_id, _drawn_for -> :ok end)
    stub(Bot.ServerMock, :withdraw_participation, fn _event_id, _person_id -> :ok end)
    stub(Bot.ServerMock, :get_date_poll, fn _event_id, _person_id -> {:error, :no_poll} end)

    stub(Bot.ServerMock, :close_date_poll, fn _event_id, _date_poll_id, _person_id ->
      {:error, :no_poll}
    end)

    stub(Bot.ServerMock, :pick_date, fn _event_id, _option_id, _person_id ->
      {:error, :no_poll}
    end)

    stub(Bot.ServerMock, :vote_on_date_poll, fn _event_id, _request -> {:error, :no_poll} end)
    stub(Bot.ServerMock, :find_events_by_name, fn _user_id, _server_id, _name -> {:ok, []} end)

    stub(Bot.ServerMock, :list_events, fn _server_id, _person_id, _page ->
      {:ok, %EventListPage{entries: [], has_older: false, has_newer: false}}
    end)

    stub(Bot.ServerMock, :get_personal_event_view, fn _event_id, _person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(),
         participation_status: nil,
         roster: []
       }}
    end)

    :ok
  end

  for {action, {handler, event_tie}} <- ButtonRouter.routes() do
    # A click carries the event ID exactly when its action is tied to an
    # event, and the number of a date, or a date poll's ID, when its action
    # is drawn for one, as the buttons the bot posts do.
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"

    custom_id =
      case event_tie do
        :event -> "#{action}:#{event_id}"
        :event_and_date -> "#{action}:#{event_id}:7"
        :event_and_date_poll -> "#{action}:#{event_id}:0193f1a2-7b3c-7def-8123-456789abcd01"
        :no_event -> action
      end

    test "the handler of the #{action} button, #{inspect(handler)}, is a ButtonHandler" do
      handler = unquote(handler)

      assert ButtonHandler in behaviours(handler)
    end

    test "a #{action} click is acknowledged, then resolves the acting Person, then reaches its handler" do
      handler = unquote(handler)
      interaction = %{button_interaction(unquote(custom_id)) | id: @interaction_id}

      expected_calls =
        [
          {Bot.DiscordApiMock, :create_interaction_response},
          {Bot.ServerMock, :resolve_person}
        ] ++ work(handler)

      calls =
        traced_calls(handler, fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert calls == expected_calls
    end
  end

  for {action, {handler, event_tie}} <- ModalRouter.routes() do
    # A submission carries the event ID exactly when its action is tied to
    # an event, as the forms the bot opens do; it carries the fields its
    # handler reads.
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    custom_id = if event_tie == :event, do: "#{action}:#{event_id}", else: action

    test "the handler of the #{action} form, #{inspect(handler)}, is a ModalHandler" do
      handler = unquote(handler)

      assert ModalHandler in behaviours(handler)
    end

    test "a #{action} submission is acknowledged, then resolves the acting Person, then reaches its handler" do
      handler = unquote(handler)

      interaction = %{
        modal_submit_interaction(unquote(custom_id), submitted_fields(unquote(action)))
        | id: @interaction_id
      }

      expected_calls =
        [
          {Bot.DiscordApiMock, :create_interaction_response},
          {Bot.ServerMock, :resolve_person}
        ] ++ work(handler)

      calls =
        traced_calls(handler, fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert calls == expected_calls
    end
  end

  for {action, {handler, event_tie}} <- SelectRouter.routes() do
    # A pick carries the event ID in its custom ID exactly when its action
    # is tied to an event, the value of an option the bot posted, an
    # event's ID, and the message it came from, as the bot drew it, which
    # an acknowledgement may draw again (an update of the message), so it
    # is acknowledged as it is in Discord.
    event_id = "0193f1a2-7b3c-7def-8123-456789abcdef"
    custom_id = if event_tie == :event, do: "#{action}:#{event_id}", else: action

    test "the handler of the #{action} dropdown, #{inspect(handler)}, is a SelectHandler" do
      handler = unquote(handler)

      assert SelectHandler in behaviours(handler)
    end

    test "a #{action} pick is acknowledged, then resolves the acting Person, then reaches its handler" do
      handler = unquote(handler)

      interaction = %{
        select_interaction(unquote(custom_id), [unquote(event_id)])
        | id: @interaction_id
      }

      expected_calls =
        [
          {Bot.DiscordApiMock, :create_interaction_response},
          {Bot.ServerMock, :resolve_person}
        ] ++ work(handler)

      calls =
        traced_calls(handler, fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert calls == expected_calls
    end
  end

  for handler <- Consumer.commands() do
    name = handler.definition().name

    test "the handler of the /#{name} command, #{inspect(handler)}, is a CommandHandler" do
      handler = unquote(handler)

      assert CommandHandler in behaviours(handler)
    end
  end

  # A command with subcommands is walked once per subcommand its
  # definition declares (option type 1), since Discord sends each of them
  # under the command's one name; a command without is walked once, as a
  # nil subcommand.
  for handler <- Consumer.commands(),
      definition = handler.definition(),
      subcommands =
        for(
          %{type: type, name: name} <- definition[:options] || [],
          type == CommandInvocation.subcommand_type(),
          do: name
        ),
      subcommand <- if(subcommands == [], do: [nil], else: subcommands) do
    name = definition.name
    invocation = Enum.join([name | List.wrap(subcommand)], " ")

    test "a /#{invocation} command is acknowledged, then resolves the acting Person, then reaches its handler" do
      handler = unquote(handler)

      interaction =
        %{command_interaction(unquote(name), unquote(subcommand)) | id: @interaction_id}
        |> with_required_options()

      test_pid = self()

      stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:acknowledged, response})
        {:ok}
      end)

      calls =
        traced_calls(handler, fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      # One handler answers every subcommand of its command, some with a
      # deferred response its work edits, others with their whole answer.
      assert_received {:acknowledged, acknowledgement}

      expected_calls =
        [
          {Bot.DiscordApiMock, :create_interaction_response},
          {Bot.ServerMock, :resolve_person}
        ] ++ command_work(handler, acknowledgement)

      assert calls == expected_calls
    end
  end

  # An autocomplete is walked for every option a command's definition
  # marks for it, its own, its subcommands' and those in its subcommand
  # groups: Discord sends one on each keystroke, and takes its choices as
  # its one response, so no Person is resolved and no work follows.
  @autocomplete_options for handler <- Consumer.commands(),
                            definition = handler.definition(),
                            {path, option} <-
                              autocomplete_options(definition[:options] || []),
                            do: {handler, definition.name, path, option}

  # Should the definitions lose their autocomplete marks, the walk below
  # would generate no test and stay green. The options are read again at
  # run time, the same way, so the compiler does not settle the check.
  test "walks at least one option marked for autocomplete" do
    options =
      for handler <- Consumer.commands(),
          option <- autocomplete_options(handler.definition()[:options] || []),
          do: option

    assert options != []
  end

  for {handler, name, path, option} <- @autocomplete_options do
    invocation = Enum.join([name | path], " ")

    test "an autocomplete of /#{invocation}'s #{option} is answered with its choices, without resolving the acting Person or reaching its handler's work" do
      handler = unquote(handler)

      interaction = %{
        autocomplete_at(unquote(name), unquote(path), unquote(option), "pic")
        | id: @interaction_id
      }

      expected_calls = [{Bot.DiscordApiMock, :create_interaction_response}]

      calls =
        traced_calls(handler, fn ->
          Consumer.handle_event({:INTERACTION_CREATE, interaction, %WSState{}})
        end)

      assert calls == expected_calls
    end
  end

  defp command_interaction(name, nil = _subcommand), do: command_interaction(name)
  defp command_interaction(name, subcommand), do: subcommand_interaction(name, subcommand)

  # /setup requires its forum option, the channel the member picked, which
  # Discord resolves; the acting member holds no admin rights, so the
  # setup answers so and touches nothing.
  defp with_required_options(%Interaction{data: %{name: "setup"} = data} = interaction) do
    forum = %Channel{id: @forum_id, name: "events", type: @forum_channel}

    options = [
      %ApplicationCommandInteractionDataOption{
        name: "forum",
        type: @channel_option,
        value: forum.id
      }
    ]

    resolved = %ApplicationCommandInteractionDataResolved{channels: %{forum.id => forum}}
    %{interaction | data: %{data | options: options, resolved: resolved}}
  end

  # /event view requires the event's name, whose value is the event's ID
  # once the member picked a suggestion.
  defp with_required_options(
         %Interaction{data: %{name: "event", options: [%{name: "view"} = view]} = data} =
           interaction
       ) do
    name = %ApplicationCommandInteractionDataOption{
      name: "name",
      type: @string_option,
      value: "0193f1a2-7b3c-7def-8123-456789abcdef"
    }

    %{interaction | data: %{data | options: [%{view | options: [name]}]}}
  end

  defp with_required_options(interaction), do: interaction

  # An event as the server answers it, for the handlers that read one.
  defp event do
    %Event{
      event_id: "0193f1a2-7b3c-7def-8123-456789abcdef",
      title: "Picnic by the lake",
      description: "",
      status: "draft",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2099-06-12 16:00:00Z],
        ends_at: ~U[2099-06-12 19:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      }
    }
  end

  # What a member types in a form, so its handler runs to its end.
  defp submitted_fields(action) when action in ["draft_event", "draft_again"] do
    %{
      "title" => "Picnic by the lake",
      "description" => "",
      "start" => "2099-06-12 18:00",
      "duration" => "3h",
      "time_zone" => "Europe/Paris"
    }
  end

  defp submitted_fields("set_date"),
    do: %{"start" => "2099-06-12 18:00", "duration" => "3h", "time_zone" => "Europe/Paris"}

  defp submitted_fields(_action), do: %{}

  # A command acknowledged with a deferred response (type 5) is answered
  # by its work; one whose acknowledgement is its whole answer, a message
  # or a form, has none.
  defp command_work(handler, %{type: 5}), do: [{handler, :handle}]
  defp command_work(_handler, _whole_answer), do: []

  # A handler whose acknowledgement is the whole answer, as a form that
  # opens, has no work, so the click ends once the Person is resolved.
  defp work(handler) do
    if work?(handler), do: [{handler, :handle}], else: []
  end

  # function_exported?/3 sees only a loaded module's functions.
  defp work?(handler) do
    Code.ensure_loaded!(handler)
    Enum.any?([2, 3], &function_exported?(handler, :handle, &1))
  end

  defp behaviours(module) do
    module.module_info(:attributes)
    |> Keyword.get_values(:behaviour)
    |> List.flatten()
  end

  # Runs `fun` in the test process and returns, in the order they were
  # made, its calls to the acknowledgement, to the Person's resolution and
  # to the handler's work. Tracing sees every call, whatever the handler
  # does with it, and a process's trace messages reach the tracer in order.
  # A process cannot be its own tracer, so a task collects them. The trace
  # session is the test's own, so no other test is traced.
  defp traced_calls(handler, fun) do
    # Tracing a function needs its module loaded, which a module is only
    # once first called.
    Code.ensure_loaded!(handler)
    tracer = start_supervised!({Task, &collect_traced_calls/0})
    session = :trace.session_create(:interaction_tables_test, tracer, [])

    try do
      for mfa <-
            [
              {Bot.DiscordApiMock, :create_interaction_response, 2},
              {Bot.ServerMock, :resolve_person, 1}
            ] ++ handle_mfa(handler) do
        traced = :trace.function(session, mfa, true, [])

        assert traced == 1,
               "Expected to trace exactly one function matching #{inspect(mfa)}, " <>
                 "but #{traced} matched: the test traces a handler's one handle callback"
      end

      assert :trace.process(session, self(), true, [:call]) == 1,
             "Could not start tracing the test process's calls"

      log = capture_log(fun)

      assert :trace.process(session, self(), false, [:call]) == 1,
             "Could not stop tracing the test process's calls"

      refute log =~ ~r/\[error\][^\n]*#{@interaction_id}/,
             "The handler did not run to its end, so the test's stubs or interaction " <>
               "no longer fit it:\n#{log}"

      ref = :trace.delivered(session, self())

      receive do
        {:trace_delivered, _tracee, ^ref} -> :ok
      end

      send(tracer, {:calls, self()})

      receive do
        {:traced_calls, calls} -> calls
      end
    after
      :trace.session_destroy(session)
    end
  end

  defp handle_mfa(handler) do
    if work?(handler), do: [{handler, :handle, :_}], else: []
  end

  defp collect_traced_calls(calls \\ []) do
    receive do
      {:trace, _pid, :call, {module, function, _arguments}} ->
        collect_traced_calls([{module, function} | calls])

      {:calls, test_pid} ->
        send(test_pid, {:traced_calls, Enum.reverse(calls)})
    end
  end
end
