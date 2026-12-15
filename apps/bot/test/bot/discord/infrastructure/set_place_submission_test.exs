defmodule Bot.Discord.Infrastructure.SetPlaceSubmissionTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PlaceForm
  alias Bot.Discord.Infrastructure.ModalRouter
  alias Nostrum.Struct.Message.Component

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "set_place:#{@event_id}"
  @place "The boathouse, north shore"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The form was opened from the setup card, so the submission updates
  # that card (a deferred update, type 6), redrawn from the event the
  # server answered, which shows the place.
  test "sets the place typed for the Person who submitted, redraws the setup card from the event answered and ends done" do
    interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
    with_place = %{event() | place: @place}
    expected_field = %{name: "Where", value: @place}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :set_place, fn @event_id, %{person_id: @person_id, place: @place} ->
      {:ok, with_place}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:acknowledged, %{type: 6}}
    assert_received {:edited, %{embeds: [%{fields: fields}]}}
    assert {expected_field in fields, ended} == {true, :done}
    refute log =~ @place
  end

  # The server answers the event without its date poll, which an event
  # picking a date shows where its date was: the event is read again for
  # the card, as the Person who set the place may see it.
  test "redraws the setup card of an event picking a date from the event read again, with its poll" do
    interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
    answered = %{event() | status: "picking_a_date", schedule: nil, place: @place}
    test_pid = self()

    expect(Bot.ServerMock, :set_place, fn @event_id, _request -> {:ok, answered} end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
      {:ok, %{answered | date_poll: poll()}}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:edited, %{embeds: [%{fields: [options_field | _more]}]}}

    assert {options_field.name, ended} ==
             {"Date options (Europe/Paris, then your time zone)", :done}
  end

  # The place is set: the member is told so, and to refresh the card.
  test "says privately the place is set and to refresh the card when an event picking a date cannot be read again, and ends done" do
    interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
    answered = %{event() | status: "picking_a_date", schedule: nil, place: @place}
    expected_message = %{content: PlaceForm.card_not_redrawn(), flags: 64}
    test_pid = self()

    expect(Bot.ServerMock, :set_place, fn @event_id, _request -> {:ok, answered} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == :done
  end

  # The card stays as it was, still true as of its last draw: a private
  # message beside it says why the place was not set, and the interaction
  # log names the refusal.
  for reason <- [
        :not_found,
        :not_an_organizer,
        :already_took_place,
        :already_cancelled,
        :place_too_long,
        :unavailable,
        :rejected
      ] do
    test "says privately why the place was not set when the server answers #{reason}, leaving the card, and ends refused" do
      reason = unquote(reason)
      interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
      expected_message = %{content: PlaceForm.failure(reason), flags: 64}
      test_pid = self()

      expect(Bot.ServerMock, :set_place, fn @event_id, _request -> {:error, reason} end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason}
      refute log =~ @place
    end
  end

  # Without the Person, the place cannot be set for them: an unresolved
  # Person is the server's failure, and a resolution that crashed the
  # bot's. The server is not asked.
  for {label, resolution, reason} <- [
        {"the server could not resolve", {:error, :timeout}, :unavailable},
        {"the resolution crashed in the bot", :crash, :crashed}
      ] do
    test "says privately the place was not set when #{label} the Person, and ends refused" do
      reason = unquote(reason)
      resolution = unquote(Macro.escape(resolution))
      interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
      expected_message = %{content: PlaceForm.failure(reason), flags: 64}
      test_pid = self()

      stub(Bot.ServerMock, :resolve_person, fn _member -> resolve(resolution) end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason}
    end
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, which hold what the member typed, and the member still gets an
  # answer.
  test "says privately the place was not set, logs the crash without the place and ends refused as crashed, when setting it crashes" do
    interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
    expected_message = %{content: PlaceForm.failure(:crashed), flags: 64}

    expected_line =
      "[error] Setting the place of the event of the form submission 1300000000000000006 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :set_place, fn _event_id, request ->
      raise ArgumentError, "bad port: " <> request.place
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert {log =~ expected_line, log =~ @place, ended} == {true, false, {:refused, :crashed}}
  end

  # Reading the form is guarded as setting the place is: a crash there (a
  # component of a shape the bot does not expect, here an action row
  # holding no text input) still answers the member, and its log line
  # holds nothing they typed.
  test "says privately the place was not set when reading the form crashed, logging nothing typed, and ends refused" do
    typed = modal_submit_interaction(@custom_id, %{"place" => @place})
    broken_row = %Component{type: 1, components: [nil]}

    interaction =
      put_in(typed.data.components, typed.data.components ++ [broken_row])

    expected_message = %{content: PlaceForm.failure(:crashed), flags: 64}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert {ended, log =~ @place} == {{:refused, :crashed}, false}
  end

  # The place is set either way; the log says the card could not be
  # redrawn, and the interaction log how the answer went.
  for {label, edit_answer, expected_line, expected_ended} <- [
        {"refuses", {:error, :unknown_message},
         "[error] Could not redraw the setup card of the form submission 1300000000000000006 " <>
           "after setting the place: :unknown_message", {:answer_failed, :done}},
        {"crashes", :crash,
         "[error] The call to Discord that redraws the setup card of the form submission " <>
           "1300000000000000006 after setting the place crashed, so whether Discord got it " <>
           "is unknown: ", {:answer_unknown, :done}}
      ] do
    test "logs, and ends saying so, when the redraw of the setup card #{label}" do
      interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
      edit_answer = unquote(Macro.escape(edit_answer))

      stub(Bot.ServerMock, :set_place, fn _event_id, _request -> {:ok, event()} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        answer(edit_answer)
      end)

      {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert {log =~ unquote(expected_line), ended} ==
               {true, unquote(Macro.escape(expected_ended))}
    end
  end

  # The card stays as it was either way; the log says the member was not
  # told why, and the interaction log how the answer went.
  for {label, followup_answer, expected_line, expected_ended} <- [
        {"refuses", {:error, :unknown_webhook},
         "[error] Could not say that the place of the form submission 1300000000000000006 " <>
           "was not set: :unknown_webhook", {:answer_failed, {:refused, :unavailable}}},
        {"crashes", :crash,
         "[error] The call to Discord that says the place of the form submission " <>
           "1300000000000000006 was not set crashed, so whether Discord got it is unknown: ",
         {:answer_unknown, {:refused, :unavailable}}}
      ] do
    test "logs, and ends saying so, when the private message saying the place was not set #{label}" do
      interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
      followup_answer = unquote(Macro.escape(followup_answer))

      stub(Bot.ServerMock, :set_place, fn _event_id, _request -> {:error, :unavailable} end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
        answer(followup_answer)
      end)

      {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert {log =~ unquote(expected_line), ended} ==
               {true, unquote(Macro.escape(expected_ended))}
    end
  end

  # Reachable through a bug in drawing the card, for an event the server
  # answered (here one with no title, which no server sends). The place is
  # set, so the member must not read that it was not, nor try again for
  # nothing: they are told it is set, and to refresh the card.
  test "says privately the place is set but the card was not redrawn, logs the crash and ends done, when drawing the card crashes" do
    interaction = modal_submit_interaction(@custom_id, %{"place" => @place})
    expected_message = %{content: PlaceForm.card_not_redrawn(), flags: 64}

    expected_line =
      "[error] Drawing the setup card of event #{@event_id}, whose place the form submission " <>
        "1300000000000000006 set, crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :set_place, fn _event_id, _request ->
      {:ok, %{event() | title: nil, place: @place}}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert {log =~ expected_line, ended} == {true, :done}
  end

  defp answer(:crash), do: raise("Discord call crashed")
  defp answer(answer), do: answer

  defp resolve(:crash), do: raise("resolving crashed")
  defp resolve(failure), do: failure

  defp event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "draft",
      mode: :call_for_interest,
      schedule: nil
    }
  end

  # 18:00 in Paris is 16:00 UTC in June.
  defp poll do
    %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "open",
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
end
