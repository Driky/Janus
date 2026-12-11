defmodule Server.EventPlanning.Application.RecordForumPostTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.Application.RecordForumPost
  alias Server.EventPlanning.Domain.ChannelId
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @post_id "1578694137836732500"

  test "records the post of a published event that has none yet" do
    published = published!()
    expected_post_id = ChannelId.new!(@post_id)

    {:ok, recorded} =
      RecordForumPost.run(EctoEventRepository, %{event_id: published.id.value, post_id: @post_id})

    assert {recorded.forum_post.post_id, EctoEventRepository.fetch(published.id)} ==
             {expected_post_id, {:ok, recorded}}
  end

  # The bot retries a record whose answer it did not get.
  test "answers a retry of the post recorded with the event as it is" do
    published = published!()
    input = %{event_id: published.id.value, post_id: @post_id}
    {:ok, recorded} = RecordForumPost.run(EctoEventRepository, input)

    assert RecordForumPost.run(EctoEventRepository, input) == {:ok, recorded}
  end

  # A draft has no forum channel yet, so no post.
  test "refuses a post for a draft, recording nothing" do
    draft = draft!()

    result =
      RecordForumPost.run(EctoEventRepository, %{event_id: draft.id.value, post_id: @post_id})

    assert {result, EctoEventRepository.fetch(draft.id)} ==
             {{:error, :not_published}, {:ok, draft}}
  end

  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event under an ID #{label}" do
      result =
        RecordForumPost.run(EctoEventRepository, %{event_id: unquote(event_id), post_id: @post_id})

      assert result == {:error, :not_found}
    end
  end

  # The spec's pattern lets a final newline through; the domain refuses it.
  test "refuses a post ID that is no snowflake, naming the field" do
    published = published!()
    expected_message = ChannelId.rule()

    result =
      RecordForumPost.run(EctoEventRepository, %{
        event_id: published.id.value,
        post_id: @post_id <> "\n"
      })

    assert result == {:error, {:invalid, [:post_id], expected_message}}
  end

  # The bot that created the other post reads the event to learn which
  # post won, and deletes its own.
  test "refuses another post once one is recorded, keeping the first" do
    published = published!()
    other_post_id = "1578694137836732501"
    input = %{event_id: published.id.value, post_id: @post_id}
    {:ok, recorded} = RecordForumPost.run(EctoEventRepository, input)

    result = RecordForumPost.run(EctoEventRepository, %{input | post_id: other_post_id})

    assert {result, EctoEventRepository.fetch(published.id)} ==
             {{:error, :another_post_recorded}, {:ok, recorded}}
  end

  defp published! do
    draft = draft!()

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          event_id: draft.id.value,
          acting_person_id: @organizer_id
        },
        @now
      )

    published
  end

  defp draft! do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "discord-interaction:" <> unique_snowflake(),
          discord_server_id: "1100000000000000001",
          title: "Picnic by the lake",
          description: "Bring something to share.",
          mode: "fixed_date",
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
