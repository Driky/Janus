defmodule Server.EventPlanning.Domain.ParticipationTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.Domain.InterestDeclared
  alias Server.EventPlanning.Domain.Participation
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Title

  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @organizer PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @person PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")

  for status <- [:gauging_interest, :picking_a_date, :scheduled] do
    test "makes a Person Interested in an event that is #{status}, recording InterestDeclared" do
      event = event(unquote(status))

      expected_participation = %Participation{
        event_id: @event_id,
        person_id: @person,
        status: :interested
      }

      expected_recorded = [%InterestDeclared{event_id: @event_id, person_id: @person}]

      result = Participation.declare_interest(event, @person, nil)

      assert result == {:ok, expected_participation, expected_recorded}
    end
  end

  # An event as Event Planning would hold it in each status: a draft has no
  # forum channel, every later status has one.
  defp event(status) do
    %Event{
      id: @event_id,
      discord_server_id: DiscordServerId.new!("1100000000000000001"),
      status: status,
      title: Title.new!("Picnic by the lake"),
      description: Description.new!(""),
      schedule: nil,
      organizer_ids: [@organizer],
      forum_post: forum_post(status)
    }
  end

  defp forum_post(:draft), do: nil

  defp forum_post(_status),
    do: ForumPostReference.in_forum(ChannelId.new!("1578694137836732426"))
end
