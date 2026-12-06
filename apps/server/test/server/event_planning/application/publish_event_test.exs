defmodule Server.EventPlanning.Application.PublishEventTest do
  use Server.DataCase, async: true

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.Domain.ForumPostReference
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @discord_server_id "1100000000000000001"

  test "publishes an organizer's draft, scheduled, in their Discord server's forum channel" do
    draft = draft!()

    expected_forum_post = %ForumPostReference{
      forum_channel_id: ChannelId.new!(ForumChannelsStubs.forum_channel_id()),
      post_id: nil
    }

    {:ok, published} =
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, %{
        event_id: draft.id.value,
        acting_person_id: @organizer_id,
        server_admin_of: nil
      })

    assert {published.status, published.forum_post} == {:scheduled, expected_forum_post}
  end

  defp draft! do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:1300000000000000020",
          discord_server_id: @discord_server_id,
          title: "Picnic by the lake",
          description: "Bring something to share.",
          schedule: %{
            starts_at_local: "2027-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 180
          }
        },
        @now
      )

    event
  end
end
