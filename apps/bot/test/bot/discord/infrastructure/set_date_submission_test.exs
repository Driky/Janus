defmodule Bot.Discord.Infrastructure.SetDateSubmissionTest do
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
  @custom_id "set_date:#{@event_id}"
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
  # server answered: scheduled, its date fixed, with no Set date button.
  test "sets the date typed for the Person who submitted, redraws the setup card from the event answered and ends done" do
    interaction = modal_submit_interaction(@custom_id, @typed)
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :set_date, fn @event_id,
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
    assert {when_field.name, ended} == {"When", :done}
  end

  # What the bot cannot read never reaches the server: the card stays as
  # it was, and a private message beside it says what to write.
  test "says privately what to write when the start cannot be read, asking the server nothing, and ends refused" do
    interaction = modal_submit_interaction(@custom_id, %{@typed | "start" => "3 July"})
    expected_message = %{content: DateForm.failure(:invalid_start), flags: 64}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == {:refused, :invalid_start}
  end

  # Reading the form is guarded as making the change is: a crash there
  # (a component of a shape the bot does not expect, here a start that is
  # no text) still answers the member, and its log line holds nothing
  # they typed.
  test "says privately the date was not set when reading the form crashed, logging nothing typed, and ends refused" do
    typed_zone = "Europe/Lisbon"
    interaction = modal_submit_interaction(@custom_id, %{@typed | "start" => 1930})
    expected_message = %{content: DateForm.failure(:crashed), flags: 64}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert {ended, log =~ typed_zone} == {{:refused, :crashed}, false}
  end

  # The card stays as it was, still true as of its last draw: a private
  # message beside it says why the date was not set, and the interaction
  # log names the refusal.
  for reason <- [
        :not_found,
        :not_an_organizer,
        :not_published,
        :already_scheduled,
        :already_took_place,
        :already_cancelled,
        :unknown_time_zone,
        {:refused_start, "the start is in the past"},
        :unavailable,
        :rejected
      ] do
    test "says privately why the date was not set when the server answers #{inspect(reason)}, leaving the card, and ends refused" do
      reason = unquote(Macro.escape(reason))
      interaction = modal_submit_interaction(@custom_id, @typed)
      expected_message = %{content: DateForm.failure(reason), flags: 64}
      test_pid = self()

      expect(Bot.ServerMock, :set_date, fn @event_id, _request -> {:error, reason} end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason_atom(reason)}
    end
  end

  # Without the Person, the date cannot be set for them: an unresolved
  # Person is the server's failure, and a resolution that crashed the
  # bot's. The server is not asked.
  for {label, resolution, reason} <- [
        {"the server could not resolve", {:error, :timeout}, :unavailable},
        {"the resolution crashed in the bot", :crash, :crashed}
      ] do
    test "says privately the date was not set when #{label} the Person, and ends refused" do
      reason = unquote(reason)
      resolution = unquote(Macro.escape(resolution))
      interaction = modal_submit_interaction(@custom_id, @typed)
      expected_message = %{content: DateForm.failure(reason), flags: 64}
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

  # The interaction ends with an atom: a refusal that carries the
  # server's words ends with its name alone.
  defp reason_atom(reason) when is_tuple(reason), do: elem(reason, 0)
  defp reason_atom(reason), do: reason

  defp resolve(:crash), do: raise("resolving crashed")
  defp resolve(failure), do: failure

  # A call for interest whose date was set: scheduled, its date fixed.
  defp scheduled do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "scheduled",
      mode: :call_for_interest,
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
