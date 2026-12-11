defmodule Bot.Discord.Infrastructure.WithdrawParticipationButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.PersonalEventView
  alias Bot.Discord.Domain.RosterParticipant
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.OverviewTabMessage

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "withdraw:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The click withdraws the Person who clicked, then reads their view
  # again and redraws the tab in place (a deferred update, type 6), now
  # showing them Withdrawn, with no Withdraw. No confirmation step: the
  # click withdraws. The organizers are told from the domain event, not
  # by the click.
  test "withdraws the Person who clicked, reads the view again, redraws the tab in place and ends done" do
    interaction = button_interaction(@custom_id)
    withdrawn = %{view() | participation_status: "withdrawn", roster: []}
    expected_acknowledgement = %{type: 6}
    expected_edit = withdrawn |> OverviewTab.card() |> OverviewTabMessage.edit()
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :withdraw_participation, fn @event_id, person_id ->
      send(test_pid, {:withdrawn, person_id})
      :ok
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, person_id ->
      send(test_pid, {:read_for, person_id})
      {:ok, withdrawn}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:withdrawn, @person_id}
    assert_received {:read_for, @person_id}
    assert_received {:edited, ^expected_edit}
    assert ended == :done
  end

  defp view do
    %PersonalEventView{
      event: %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "gauging_interest",
        mode: :call_for_interest,
        schedule: nil
      },
      participation_status: "interested",
      roster: [
        %RosterParticipant{
          person_id: @person_id,
          display_name: "Ada",
          discord_user_id: "80351110224678912",
          status: "interested"
        }
      ]
    }
  end
end
