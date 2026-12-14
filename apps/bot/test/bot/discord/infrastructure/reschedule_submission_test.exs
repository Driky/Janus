defmodule Bot.Discord.Infrastructure.RescheduleSubmissionTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ModalRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "reschedule:#{@event_id}"
  @typed %{"start" => "2027-07-03 19:30", "duration" => "4h", "time_zone" => "Europe/Lisbon"}
  @schedule %{
    starts_at_local: "2027-07-03T19:30",
    duration_minutes: 240,
    time_zone: "Europe/Lisbon"
  }

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The form was opened from the setup card, so the submission updates
  # that card (a deferred update, type 6), redrawn from the event the
  # server answered: scheduled, with its new date.
  test "reschedules to the date typed for the Person who submitted, redraws the setup card from the event answered and ends done" do
    interaction = modal_submit_interaction(@custom_id, @typed)
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :reschedule_event, fn @event_id,
                                                 %{person_id: @person_id, schedule: @schedule} ->
      {:ok, scheduled()}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:acknowledged, %{type: 6}}
    assert_received {:edited, %{embeds: [%{fields: [when_field | _more]}]}}
    assert {when_field.value =~ "Sat 3 Jul 2027, 19:30", ended} == {true, :done}
  end

  # What the bot cannot read never reaches the server, and every refusal
  # leaves the card as it was, still true as of its last draw: a private
  # message beside it says why in the Reschedule form's words, and the
  # interaction log names the refusal.
  test "says privately what to write when the start cannot be read, asking the server nothing, and ends refused" do
    interaction = modal_submit_interaction(@custom_id, %{@typed | "start" => "3 July"})
    expected_message = %{content: DateForm.reschedule_failure(:invalid_start), flags: 64}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == {:refused, :invalid_start}
  end

  for reason <- [
        :not_found,
        :not_an_organizer,
        :not_published,
        :not_scheduled,
        :already_took_place,
        :already_cancelled,
        :unknown_time_zone,
        {:refused_start, "the start is in the past"},
        :unavailable,
        :rejected
      ] do
    test "says privately why the event was not rescheduled when the server answers #{inspect(reason)}, leaving the card, and ends refused" do
      reason = unquote(Macro.escape(reason))
      interaction = modal_submit_interaction(@custom_id, @typed)
      expected_message = %{content: DateForm.reschedule_failure(reason), flags: 64}
      test_pid = self()

      expect(Bot.ServerMock, :reschedule_event, fn @event_id, _request -> {:error, reason} end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason_atom(reason)}
    end
  end

  # Without the Person, the event cannot be rescheduled for them: an
  # unresolved Person is the server's failure, and a resolution that
  # crashed the bot's. The server is not asked.
  for {label, resolution, reason} <- [
        {"the server could not resolve", {:error, :timeout}, :unavailable},
        {"the resolution crashed in the bot", :crash, :crashed}
      ] do
    test "says privately the event was not rescheduled when #{label} the Person, and ends refused" do
      reason = unquote(reason)
      resolution = unquote(Macro.escape(resolution))
      interaction = modal_submit_interaction(@custom_id, @typed)
      expected_message = %{content: DateForm.reschedule_failure(reason), flags: 64}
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
  # carry, and the line names the reschedule, so an operator tells a
  # failed Reschedule from a failed Set date.
  test "logs a crash of the reschedule as rescheduling, without the date typed" do
    interaction = modal_submit_interaction(@custom_id, @typed)

    expected_line =
      "[error] Rescheduling of the event of the form submission 1300000000000000006 crashed: "

    stub(Bot.ServerMock, :reschedule_event, fn _event_id, request ->
      raise ArgumentError, "bad port: " <> request.schedule.starts_at_local
    end)

    stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message -> {:ok, %{}} end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert {log =~ expected_line, log =~ @schedule.starts_at_local, ended} ==
             {true, false, {:refused, :crashed}}
  end

  # The card stays as it was; the log says the member was not told why
  # the date was not moved, naming the reschedule rather than a date set.
  test "logs that it could not say the date was not moved, when the private message is refused" do
    interaction = modal_submit_interaction(@custom_id, @typed)

    expected_line =
      "[error] Could not say that the date of the form submission 1300000000000000006 " <>
        "was not moved: :unknown_webhook"

    stub(Bot.ServerMock, :reschedule_event, fn _event_id, _request -> {:error, :unavailable} end)

    stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
      {:error, :unknown_webhook}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert {log =~ expected_line, ended} == {true, {:answer_failed, {:refused, :unavailable}}}
  end

  # The interaction ends with an atom: a refusal that carries the
  # server's words ends with its name alone.
  defp reason_atom(reason) when is_tuple(reason), do: elem(reason, 0)
  defp reason_atom(reason), do: reason

  defp resolve(:crash), do: raise("resolving crashed")
  defp resolve(failure), do: failure

  # Reachable through a bug in drawing the card, for an event the server
  # answered (here one with no title, which no server sends). The event
  # is rescheduled, so the member must not read that it was not, nor try
  # again for nothing: they are told it is, and to refresh the card.
  test "says privately the event is rescheduled but the card was not redrawn, and ends done, when drawing the card crashes" do
    interaction = modal_submit_interaction(@custom_id, @typed)

    expected_message = %{
      content:
        "The event is rescheduled, but the bot could not redraw this card. Refresh it to " <>
          "see the new date.",
      flags: 64
    }

    test_pid = self()

    stub(Bot.ServerMock, :reschedule_event, fn _event_id, _request ->
      {:ok, %{scheduled() | title: nil}}
    end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    expected_line =
      "[error] Drawing the setup card of event #{@event_id}, whose date the form submission " <>
        "1300000000000000006 moved, crashed: "

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert {ended, log =~ expected_line} == {:done, true}
  end

  # A scheduled event at its new date.
  defp scheduled do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2027-07-03 18:30:00Z],
        ends_at: ~U[2027-07-03 22:30:00Z],
        time_zone: "Europe/Lisbon",
        duration_minutes: 240,
        tentative: false
      }
    }
  end
end
