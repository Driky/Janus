defmodule Server.EventPlanning.Domain.EventTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDate
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Title

  @event_id EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c")
  @drafter PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b")
  @discord_server_id DiscordServerId.new!("1100000000000000001")
  @title Title.new!("Picnic by the lake")
  @description Description.new!("Bring something to share.")
  @date %EventDate{value: ~D[2027-06-12]}

  test "drafts an event as a draft whose one organizer is the Person who drafted it" do
    expected_event = %Event{
      id: @event_id,
      discord_server_id: @discord_server_id,
      status: :draft,
      title: @title,
      description: @description,
      date: @date,
      organizer_ids: [@drafter]
    }

    {event, _event_drafted} = draft()

    assert event == expected_event
  end

  defp draft,
    do: Event.draft(@event_id, @discord_server_id, @drafter, @title, @description, @date)
end
