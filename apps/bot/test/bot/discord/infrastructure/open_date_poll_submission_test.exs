defmodule Bot.Discord.Infrastructure.OpenDatePollSubmissionTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Infrastructure.ModalRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "open_date_poll:#{@event_id}"
  @typed %{
    "options" => "2099-06-13 18:00\n2099-06-14 18:00",
    "duration" => "3h",
    "time_zone" => "Europe/Paris",
    "deadline" => "2099-06-10 18:00"
  }
  @unchecked %{"settings" => []}
  @stated %{
    options: ["2099-06-13T18:00", "2099-06-14T18:00"],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2099-06-10T18:00",
    bump_every_day: false,
    auto_accept: false
  }
  @try_again [
    %{
      type: 1,
      components: [
        %{type: 2, style: 2, label: "Try again", custom_id: "open_date_poll_again:#{@event_id}"}
      ]
    }
  ]

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The form was opened from the setup card, so the submission updates
  # that card (a deferred update, type 6). The server answers the poll,
  # not the event, so the event is read again for the card: picking a
  # date, its poll where its date was.
  test "opens the poll stated for the Person who submitted, redraws the setup card from the event read again and ends done" do
    interaction = label_modal_submit_interaction(@custom_id, @typed, @unchecked)
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :open_date_poll, fn @event_id,
                                               %{person_id: @person_id, poll: @stated} ->
      {:ok, poll()}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking_a_date()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:acknowledged, %{type: 6}}
    assert_received {:edited, %{embeds: [%{fields: [options_field | _more]}]}}

    assert {options_field.name, ended} ==
             {"Date options (Europe/Paris, then your time zone)", :done}
  end

  test "opens the poll with Bump every day and Auto-accept the clear leader on when their boxes are checked" do
    picked = %{"settings" => ["bump_every_day", "auto_accept"]}
    interaction = label_modal_submit_interaction(@custom_id, @typed, picked)
    test_pid = self()

    expect(Bot.ServerMock, :open_date_poll, fn @event_id, %{poll: stated} ->
      send(test_pid, {:stated, stated})
      {:ok, poll()}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking_a_date()} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:ok, %{}}
    end)

    {_ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:stated, %{bump_every_day: true, auto_accept: true}}
  end

  # The poll is open: opening it again would be refused, so the member is
  # told it is open and to refresh, and the interaction ends done.
  test "says privately the poll is open and to refresh the card when the event cannot be read again, and ends done" do
    interaction = label_modal_submit_interaction(@custom_id, @typed, @unchecked)
    expected_message = %{content: DatePollForm.card_not_redrawn(), flags: 64}
    test_pid = self()

    expect(Bot.ServerMock, :open_date_poll, fn @event_id, _request -> {:ok, poll()} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == :done
  end

  # What the bot cannot read never reaches the server: the card stays as
  # it was, and a private message beside it names the field and what to
  # write, with Try again, which opens the form anew.
  for {field, typed, reason} <- [
        {"options", "2099-06-13 18:00\nthe day after", {:invalid_option, 2}},
        {"duration", "a while", :invalid_duration},
        {"time_zone", " ", :missing_time_zone},
        {"deadline", "10 June", :invalid_deadline}
      ] do
    test "says privately what to write in #{field} when it cannot be read, with Try again, asking the server nothing, and ends refused" do
      reason = unquote(Macro.escape(reason))
      typed = Map.put(@typed, unquote(field), unquote(typed))
      interaction = label_modal_submit_interaction(@custom_id, typed, @unchecked)

      expected_message = %{
        content: DatePollForm.failure(reason),
        flags: 64,
        components: @try_again,
        embeds: [DatePollForm.entered(reason, typed, @unchecked)]
      }

      test_pid = self()

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason_atom(reason)}
    end
  end

  # What the server refuses of the form, another submission may put
  # right: the reply names the field, with Try again.
  for reason <- [
        :unknown_time_zone,
        :refused_duration,
        {:refused_options, "a date poll has from 2 to 25 date options"},
        {:refused_option, 1, "the date option repeats an earlier one"},
        {:refused_option, 0, "the date option is in the past"},
        {:refused_deadline, "the deadline is in the past"},
        {:refused_deadline, "the deadline is before the earliest date option"},
        :unavailable
      ] do
    test "says privately why no poll was opened when the server answers #{inspect(reason)}, with Try again, leaving the card, and ends refused" do
      reason = unquote(Macro.escape(reason))
      interaction = label_modal_submit_interaction(@custom_id, @typed, @unchecked)

      expected_message = %{
        content: DatePollForm.failure(reason),
        flags: 64,
        components: @try_again,
        embeds: [DatePollForm.entered(reason, @typed, @unchecked)]
      }

      test_pid = self()

      expect(Bot.ServerMock, :open_date_poll, fn @event_id, _request -> {:error, reason} end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason_atom(reason)}
    end
  end

  # What another submission cannot put right carries no Try again: an
  # event not theirs to change, in a status that takes no poll, or with
  # a poll open already, as the second of two submissions racing meets.
  for reason <- [
        :not_found,
        :not_an_organizer,
        :not_published,
        :poll_already_open,
        :already_scheduled,
        :already_took_place,
        :already_cancelled,
        :rejected
      ] do
    test "says privately why no poll was opened when the server answers #{inspect(reason)}, with no Try again, and ends refused" do
      reason = unquote(reason)
      interaction = label_modal_submit_interaction(@custom_id, @typed, @unchecked)
      expected_message = %{content: DatePollForm.failure(reason), flags: 64}
      test_pid = self()

      expect(Bot.ServerMock, :open_date_poll, fn @event_id, _request -> {:error, reason} end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, reason_atom(reason)}
    end
  end

  # Reading the form is guarded as opening the poll is: a crash there (a
  # component of a shape the bot does not expect, here date options that
  # are no text) still answers the member, and its log line holds
  # nothing they typed.
  test "says privately no poll was opened when reading the form crashed, logging nothing typed, and ends refused" do
    typed_zone = "Europe/Paris"
    typed = %{@typed | "options" => 1800}
    interaction = label_modal_submit_interaction(@custom_id, typed, @unchecked)
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:followed_up, message}

    # A form the bot cannot read shows nothing entered.
    assert {message, ended, log =~ typed_zone} ==
             {%{content: DatePollForm.failure(:crashed), flags: 64, components: @try_again},
              {:refused, :crashed}, false}
  end

  # Without the Person, no poll can be opened for them: an unresolved
  # Person is the server's failure, and a resolution that crashed the
  # bot's. The server is not asked.
  for {label, resolution, reason} <- [
        {"the server could not resolve", {:error, :timeout}, :unavailable},
        {"the resolution crashed in the bot", :crash, :crashed}
      ] do
    test "says privately no poll was opened when #{label} the Person, and ends refused" do
      reason = unquote(reason)
      resolution = unquote(Macro.escape(resolution))
      interaction = label_modal_submit_interaction(@custom_id, @typed, @unchecked)
      test_pid = self()

      stub(Bot.ServerMock, :resolve_person, fn _member -> resolve(resolution) end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:followed_up, %{content: content, components: @try_again} = message}

      assert {content, message.embeds, ended} ==
               {DatePollForm.failure(reason), [DatePollForm.entered(reason, @typed, @unchecked)],
                {:refused, reason}}
    end
  end

  # The interaction ends with an atom: a refusal that carries the
  # server's words ends with its name alone.
  defp reason_atom(reason) when is_tuple(reason), do: elem(reason, 0)
  defp reason_atom(reason), do: reason

  defp resolve(:crash), do: raise("resolving crashed")
  defp resolve(failure), do: failure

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

  # The call for interest once its poll is open: picking a date, with no
  # schedule.
  defp picking_a_date do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: :call_for_interest,
      schedule: nil,
      date_poll: poll()
    }
  end
end
