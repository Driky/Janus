defmodule Server.EventPlanning.Application.GetDatePollTest do
  use Server.DataCase, async: true

  import Server.SnowflakeFixture

  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetDatePoll
  alias Server.EventPlanning.Application.OpenDatePoll
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @now ~U[2026-12-06 12:00:00Z]
  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @other_person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d"
  @stated_poll %{
    options: [%{starts_at_local: "2027-06-12T18:00"}, %{starts_at_local: "2027-06-13T18:00"}],
    duration_minutes: 180,
    time_zone: "Europe/Paris",
    deadline_at_local: "2027-06-09T18:00",
    bump_every_day: false
  }

  # Everyone who may see the event reads its poll: its organizer, any
  # other Person, and a reader acting for no Person, such as the bot's
  # domain event handlers.
  for {label, reader} <- [
        {"its organizer", @organizer_id},
        {"another Person", @other_person_id},
        {"a reader acting for no Person", nil}
      ] do
    test "answers #{label} the current poll of a published event" do
      event = publish_call_for_interest!()
      opened = open!(event)

      expected_tally = %{
        options: for(option <- opened.options, do: %{option_id: option.id, yes: 0, if_needed: 0}),
        leader: :none
      }

      assert get(event.id.value, unquote(reader)) ==
               {:ok,
                %DatePollView{poll: opened, tally: expected_tally, counted: [], own_ballot: nil}}
    end
  end

  # An event with no poll is told apart from one the reader may not see.
  test "answers that no poll was ever opened on an event gauging interest" do
    event = publish_call_for_interest!()

    assert get(event.id.value, @other_person_id) == {:error, :no_poll}
  end

  # A draft is private to its organizers, and no event has an ID that is
  # no EventId.
  for {label, arrange, reader} <- [
        {"a draft, to a Person who does not organize it", :draft, @other_person_id},
        {"a draft, to a reader acting for no Person", :draft, nil},
        {"an ID no event has", :missing, @organizer_id},
        {"a UUID of another version", :not_an_event_id, @organizer_id}
      ] do
    test "finds no event under #{label}" do
      event_id = event_id(unquote(arrange))

      assert get(event_id, unquote(reader)) == {:error, :event_not_found}
    end
  end

  defp event_id(:draft), do: draft!().id.value
  defp event_id(:missing), do: "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  defp event_id(:not_an_event_id), do: "0193a3b4-7c1e-4d2f-8a9b-0c1d2e3f4a5c"

  defp get(event_id, acting_person_id),
    do:
      GetDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        EctoParticipationRepository,
        %{event_id: event_id, acting_person_id: acting_person_id}
      )

  defp open!(event) do
    {:ok, poll} =
      OpenDatePoll.run(
        EctoEventRepository,
        EctoDatePollRepository,
        %{event_id: event.id.value, acting_person_id: @organizer_id, poll: @stated_poll},
        @now
      )

    poll
  end

  defp publish_call_for_interest! do
    draft = draft!()

    {:ok, published} =
      PublishEvent.run(
        EctoEventRepository,
        ForumChannelsStubs.WithForum,
        %{event_id: draft.id.value, acting_person_id: @organizer_id},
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
          mode: "call_for_interest",
          schedule: nil
        },
        @now
      )

    event
  end
end
