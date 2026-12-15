defmodule Bot.Discord.Infrastructure.VoteOnDatesSelectTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.VoteReply
  alias Bot.Discord.Infrastructure.DatesTabMessage
  alias Bot.Discord.Infrastructure.MessageAsReceived
  alias Bot.Discord.Infrastructure.SelectRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @saturday_id "0193f1a2-7b3c-7def-8123-456789abcd02"
  @sunday_id "0193f1a2-7b3c-7def-8123-456789abcd03"
  @monday_id "0193f1a2-7b3c-7def-8123-456789abcd04"
  @custom_id "vote_on_dates:#{@event_id}"
  # The ballot of a member who voted before they pick again.
  @answers_before %{@saturday_id => :yes, @sunday_id => :no, @monday_id => :no}

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The ballot is whole: yes for each date option selected, no for every
  # other option the dropdown was drawn with. The pick is acknowledged
  # with an update that draws the tab again as handed back, then the tab
  # is read again and redrawn with the new answers and tally.
  test "casts yes for each date option selected and no for the others, then redraws the tab with the new tally, and ends done" do
    interaction = vote_interaction([@sunday_id])
    expected_acknowledgement = %{type: 7, data: MessageAsReceived.data(interaction.message)}
    voted = poll(%{own_answers: %{@saturday_id => :no, @sunday_id => :yes, @monday_id => :no}})
    expected_edit = picking() |> DatesTab.card(voted) |> DatesTabMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :vote_on_date_poll, fn @event_id, request ->
      send(test_pid, {:voted, request})
      {:ok, voted}
    end)

    expect(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
      {:ok, %{picking() | date_poll: voted}}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}

    assert_received {:voted,
                     %{
                       person_id: @person_id,
                       answers: [{@saturday_id, :no}, {@sunday_id, :yes}, {@monday_id, :no}]
                     }}

    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  # A member who voted picks from a dropdown drawn with their yes answers
  # selected. The ballot sent is whole again, nothing of the one before
  # carried over, and the tab is redrawn even for the same selection: the
  # server, which records nothing for it, answers the poll all the same.
  for {label, picked, answers} <- [
        {"another selection", [@sunday_id, @monday_id], [:no, :yes, :yes]},
        {"the same selection again", [@saturday_id], [:yes, :no, :no]}
      ] do
    test "casts #{label} of a member who voted as a whole ballot, then redraws the tab with it selected and the new tally, and ends done" do
      interaction = vote_interaction(unquote(picked), poll(%{own_answers: @answers_before}))
      expected_answers = Enum.zip([@saturday_id, @sunday_id, @monday_id], unquote(answers))
      expected_selected = unquote(picked)
      voted = counting(poll(%{own_answers: Map.new(expected_answers)}))
      expected_edit = picking() |> DatesTab.card(voted) |> DatesTabMessage.edit()
      test_pid = self()

      expect(Bot.ServerMock, :vote_on_date_poll, fn @event_id, request ->
        send(test_pid, {:voted, request.answers})
        {:ok, voted}
      end)

      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
        {:ok, %{picking() | date_poll: voted}}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:redrawn, edit, selected(edit)})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

      assert_received {:voted, ^expected_answers}
      assert_received {:redrawn, ^expected_edit, ^expected_selected}
      assert ended == :done
    end
  end

  # The acknowledgement clears the refused selection: the dropdown shows
  # the yes answers it was drawn with, which the server still holds.
  for refusal <- [:poll_closed, :not_on_roster] do
    test "draws the dropdown back with the answers of the ballot cast before when a change is refused as #{refusal}" do
      interaction = vote_interaction([@sunday_id], poll(%{own_answers: @answers_before}))
      refusal = unquote(refusal)
      test_pid = self()

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:acknowledged_with, selected(response.data)})
        {:ok}
      end)

      stub(Bot.ServerMock, :vote_on_date_poll, fn @event_id, _request -> {:error, refusal} end)
      stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:ok, picking()} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      stub(Bot.DiscordApiMock, :create_followup_message, fn _interaction, _message ->
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

      assert_received {:acknowledged_with, [@saturday_id]}
      assert ended == {:refused, refusal}
    end
  end

  # Nothing selected is no to every date option, a vote all the same.
  test "casts no to every date option for a submission with nothing selected" do
    interaction = vote_interaction([])
    test_pid = self()

    expect(Bot.ServerMock, :vote_on_date_poll, fn @event_id, request ->
      send(test_pid, {:voted, request.answers})
      {:ok, poll(%{})}
    end)

    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id ->
      {:ok, %{picking() | date_poll: poll(%{})}}
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

    assert_received {:voted, [{@saturday_id, :no}, {@sunday_id, :no}, {@monday_id, :no}]}
    assert ended == :done
  end

  # Each refusal is told apart, privately, and the tab stays as drawn.
  for {label, refusal, reply} <- [
        {"the event is no longer available", :not_found, :no_longer_available},
        {"the event is a draft", :not_published, :not_published},
        {"the event took place or was cancelled", :no_longer_open, :no_longer_open},
        {"no poll was opened", :no_poll, :no_poll},
        {"the member is not on the roster, to click Interested first", :not_on_roster,
         :not_on_roster},
        {"the poll changed, to open the Dates tab again", :poll_changed, :poll_changed}
      ] do
    test "leaves the tab as drawn, says privately that #{label}, and ends refused as #{refusal}" do
      interaction = vote_interaction([@saturday_id])
      refusal = unquote(refusal)
      expected_message = %{content: apply(VoteReply, unquote(reply), []), flags: 64}
      test_pid = self()

      stub(Bot.ServerMock, :vote_on_date_poll, fn @event_id, _request -> {:error, refusal} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, 0, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      assert ended == {:refused, refusal}
    end
  end

  # A poll closed: the organizers pick the date while the event still
  # picks one, or the reply gives the date that was set, read again.
  for {label, read, expected} <- [
        {"the organizers pick the date", :picking, nil},
        {"the date that was set", :scheduled, :schedule},
        {"to see the Overview tab, when the event cannot be read", :unavailable, :unknown}
      ] do
    test "says privately the poll closed and #{label}, and ends refused as poll_closed" do
      interaction = vote_interaction([@saturday_id])
      test_pid = self()

      stub(Bot.ServerMock, :vote_on_date_poll, fn @event_id, _request ->
        {:error, :poll_closed}
      end)

      expect(Bot.ServerMock, :get_event, fn @event_id, @person_id -> read(unquote(read)) end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

      expected_content = VoteReply.poll_closed(expected(unquote(expected)))
      assert_received {:followed_up, %{content: ^expected_content, flags: 64}}
      assert ended == {:refused, :poll_closed}
    end
  end

  for {label, arrangement, content, reason} <- [
        {"the server is unavailable", {:error, :unavailable}, :not_confirmed, :unavailable},
        {"the server refuses", {:error, :rejected}, :not_recorded, :rejected},
        {"voting crashes", :crash, :not_confirmed, :crashed}
      ] do
    test "says privately the vote was not recorded or confirmed, and ends refused, when #{label}" do
      interaction = vote_interaction([@saturday_id])
      expected_message = %{content: apply(VoteReply, unquote(content), []), flags: 64}
      test_pid = self()

      stub(Bot.ServerMock, :vote_on_date_poll, fn @event_id, _request ->
        case unquote(Macro.escape(arrangement)) do
          :crash -> raise ArgumentError, "bad port"
          answer -> answer
        end
      end)

      expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
        send(test_pid, {:followed_up, message})
        {:ok, %{}}
      end)

      {ended, log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

      assert_received {:followed_up, ^expected_message}
      refute log =~ "bad port"
      assert ended == {:refused, unquote(reason)}
    end
  end

  test "says privately the vote is recorded and Refresh shows it, and ends done, when the tab cannot be read again" do
    interaction = vote_interaction([@saturday_id])
    expected_message = %{content: VoteReply.voted_tab_not_redrawn(), flags: 64}
    test_pid = self()

    stub(Bot.ServerMock, :vote_on_date_poll, fn @event_id, _request -> {:ok, poll(%{})} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, @person_id -> {:error, :unavailable} end)

    expect(Bot.DiscordApiMock, :create_followup_message, fn _interaction, message ->
      send(test_pid, {:followed_up, message})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> SelectRouter.route(interaction) end)

    assert_received {:followed_up, ^expected_message}
    assert ended == :done
  end

  # The pick from the tab the bot drew for `poll`, as Discord hands it
  # back: by default, for a member who has not voted.
  defp vote_interaction(values, poll \\ poll(%{})) do
    drawn = picking() |> DatesTab.card(poll) |> DatesTabMessage.edit()
    %{select_interaction(@custom_id, values) | message: as_handed_back(drawn)}
  end

  # The poll with a tally: the viewer's own ballot and nobody else's.
  defp counting(%DatePoll{own_answers: answers} = poll) do
    options =
      for option <- poll.options,
          do: %{option | yes_count: if(answers[option.option_id] == :yes, do: 1, else: 0)}

    %{poll | options: options}
  end

  # The date options a tab's dropdown is drawn with selected.
  defp selected(%{components: [%{components: [dropdown]} | _buttons]}),
    do: for(%{default: true, value: option_id} <- dropdown.options, do: option_id)

  defp read(:picking), do: {:ok, picking()}
  defp read(:scheduled), do: {:ok, scheduled()}
  defp read(:unavailable), do: {:error, :unavailable}

  defp expected(nil), do: nil
  defp expected(:schedule), do: scheduled().schedule
  defp expected(:unknown), do: :unknown

  defp scheduled do
    %{
      picking()
      | status: "scheduled",
        schedule: %EventSchedule{
          starts_at: ~U[2027-06-12 16:00:00Z],
          ends_at: ~U[2027-06-12 19:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180,
          tentative: false
        }
    }
  end

  defp picking do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "picking_a_date",
      mode: "call_for_interest",
      schedule: nil
    }
  end

  defp poll(overrides) do
    struct!(
      %DatePoll{
        date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
        status: "open",
        deadline_at: ~U[2027-06-09 16:00:00Z],
        duration_minutes: 180,
        time_zone: "Europe/Paris",
        bump_every_day: false,
        options:
          for {id, day} <- [{@saturday_id, 12}, {@sunday_id, 13}, {@monday_id, 14}] do
            %{
              option_id: id,
              starts_at: DateTime.new!(Date.new!(2027, 6, day), ~T[16:00:00]),
              yes_count: 0,
              if_needed_count: 0
            }
          end
      },
      overrides
    )
  end
end
