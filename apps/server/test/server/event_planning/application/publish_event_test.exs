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
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          event_id: draft.id.value,
          acting_person_id: @organizer_id,
          server_admin_of: nil
        },
        @now
      )

    assert {published.status, published.forum_post} == {:scheduled, expected_forum_post}
  end

  # A server admin acts as organizer on any event of their Discord server.
  test "publishes a draft for a server admin of its Discord server who does not organize it" do
    draft = draft!()
    server_admin_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{
          event_id: draft.id.value,
          acting_person_id: server_admin_id,
          server_admin_of: @discord_server_id
        },
        @now
      )

    assert published.status == :scheduled
  end

  # A draft is private to its organizers, and the server admins of its
  # Discord server act as organizers: anyone else may not see it, and
  # telling it apart from a missing event would reveal it.
  for {label, server_admin_of} <- [
        {"a Person who neither organizes it nor is server admin anywhere", nil},
        {"a server admin of another Discord server", "1100000000000000002"}
      ] do
    test "finds no event for #{label} publishing a draft, and publishes nothing" do
      draft = draft!()
      other_person_id = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"

      result =
        PublishEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          %{
            event_id: draft.id.value,
            acting_person_id: other_person_id,
            server_admin_of: unquote(server_admin_of)
          },
          @now
        )

      assert {result, EctoEventRepository.fetch(draft.id)} == {{:error, :not_found}, {:ok, draft}}
    end
  end

  # The API spec takes any UUID, and EventIds are UUIDv7s only.
  for {label, event_id} <- [
        {"no event has", "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"},
        {"is a UUID of another version, which no event has",
         "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"}
      ] do
    test "finds no event under an ID #{label}" do
      result =
        PublishEvent.run(
          EctoEventRepository,
          ForumChannelsStubs.WithForum,
          %{
            event_id: unquote(event_id),
            acting_person_id: @organizer_id,
            server_admin_of: nil
          },
          @now
        )

      assert result == {:error, :not_found}
    end
  end

  # A second click, or two clicks racing: the event is published already.
  test "refuses to publish an event that is no longer a draft, recording nothing more" do
    draft = draft!()
    input = %{event_id: draft.id.value, acting_person_id: @organizer_id, server_admin_of: nil}

    {:ok, _published} =
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input, @now)

    expected_outbox_count = 2

    result = PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input, @now)

    assert {result, Repo.aggregate(Server.DomainEvents.OutboxRow, :count)} ==
             {{:error, :not_a_draft}, expected_outbox_count}
  end

  # A server admin must run /setup first; the draft stays a draft.
  test "refuses to publish a draft whose Discord server has no forum channel, recording nothing" do
    draft = draft!()
    expected_outbox_count = 1

    result =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithoutForum,
        %{
          event_id: draft.id.value,
          acting_person_id: @organizer_id,
          server_admin_of: nil
        },
        @now
      )

    assert {result, EctoEventRepository.fetch(draft.id),
            Repo.aggregate(Server.DomainEvents.OutboxRow, :count)} ==
             {{:error, :no_forum_channel}, {:ok, draft}, expected_outbox_count}
  end

  # A draft that could not be published anyway: a Discord server admin is
  # never sent to run /setup for it.
  test "refuses to publish a draft whose start has passed before it looks for a forum channel, recording nothing" do
    draft = draft!()
    a_minute_after_start = ~U[2027-06-12 16:01:00Z]
    expected_outbox_count = 1
    input = %{event_id: draft.id.value, acting_person_id: @organizer_id, server_admin_of: nil}

    result =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithoutForum,
        input,
        a_minute_after_start
      )

    assert {result, EctoEventRepository.fetch(draft.id),
            Repo.aggregate(Server.DomainEvents.OutboxRow, :count)} ==
             {{:error, :start_passed}, {:ok, draft}, expected_outbox_count}
  end

  # A second click once the event has started: it learns the event is
  # published, and the bot shows it as it is, rather than hear its start
  # has passed.
  test "says an event that is no longer a draft is not one, even once its start has passed" do
    draft = draft!()
    a_minute_after_start = ~U[2027-06-12 16:01:00Z]
    input = %{event_id: draft.id.value, acting_person_id: @organizer_id, server_admin_of: nil}

    {:ok, _published} =
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input, @now)

    result =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        input,
        a_minute_after_start
      )

    assert result == {:error, :not_a_draft}
  end

  # The event is published already, whatever forum its Discord server has
  # now (a server admin may have run /setup on another one since): the
  # second click learns it is published, not that a forum is missing.
  test "says an event that is no longer a draft is not one, even once its Discord server has no forum channel" do
    draft = draft!()
    input = %{event_id: draft.id.value, acting_person_id: @organizer_id, server_admin_of: nil}

    {:ok, _published} =
      PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input, @now)

    result = PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithoutForum, input, @now)

    assert result == {:error, :not_a_draft}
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
