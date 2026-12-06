defmodule Server.EventPlanning.ConcurrentPublishesTest do
  # Each publish must commit on a connection of its own, as in production,
  # so this test runs outside the SQL sandbox, against real Postgres, and
  # deletes what it stored. Not async: the sandbox mode is global while it
  # runs, and ExUnit runs sync tests after async ones.
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEvents.OutboxRow
  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.PublishEvent
  alias Server.EventPlanning.ForumChannelsStubs
  alias Server.EventPlanning.Infrastructure.DraftRequestRecord
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EventRecord
  alias Server.Repo

  @organizer_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a99"

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
  end

  # Two clicks on Publish at once, or the bot and the web app: every
  # publish reads a draft, but the stored event changes from a draft once
  # only, so one succeeds, the others are refused, and one EventPublished
  # is recorded.
  test "publishes of one draft at once publish it once and record one EventPublished" do
    publishes = 10
    event_id = draft!()
    on_exit(fn -> delete_stored(event_id) end)
    input = %{event_id: event_id, acting_person_id: @organizer_id, server_admin_of: nil}
    expected_results = %{ok: 1, not_a_draft: publishes - 1}
    expected_published = [{"EventPublished", %{"event_id" => event_id}}]

    results =
      1..publishes
      |> Enum.map(fn _n ->
        Task.async(fn ->
          PublishEvent.run(EctoEventRepository, ForumChannelsStubs.WithForum, input)
        end)
      end)
      |> Task.await_many()

    tally =
      Enum.frequencies_by(results, fn
        {:ok, _published} -> :ok
        {:error, reason} -> reason
      end)

    published =
      Repo.all(
        from row in OutboxRow,
          where:
            row.type == "EventPublished" and fragment("?->>'event_id'", row.payload) == ^event_id,
          select: {row.type, row.payload}
      )

    assert {tally, published} == {expected_results, expected_published}
  end

  defp draft! do
    {:ok, event, :drafted} =
      DraftEvent.run(
        EctoEventRepository,
        %{
          acting_person_id: @organizer_id,
          idempotency_key: "concurrent-publishes:#{System.unique_integer([:positive])}",
          discord_server_id: "1100000000000000099",
          title: "Picnic by the lake",
          description: "",
          schedule: %{
            starts_at_local: "2999-06-12T18:00",
            time_zone: "Europe/Paris",
            duration_minutes: 60
          }
        },
        DateTime.utc_now()
      )

    event.id.value
  end

  defp delete_stored(event_id) do
    Repo.delete_all(
      from row in OutboxRow, where: fragment("?->>'event_id'", row.payload) == ^event_id
    )

    Repo.delete_all(from request in DraftRequestRecord, where: request.event_id == ^event_id)
    Repo.delete_all(from event in EventRecord, where: event.id == ^event_id)
  end
end
