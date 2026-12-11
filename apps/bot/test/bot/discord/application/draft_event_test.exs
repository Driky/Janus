defmodule Bot.Discord.Application.DraftEventTest do
  use ExUnit.Case, async: true

  import Mox

  alias Bot.Discord.Application.DraftEvent
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule

  setup :set_mox_private
  setup :verify_on_exit!

  @member %DiscordMember{
    user_id: "80351110224678912",
    display_name: "Ada",
    server_id: "1100000000000000001",
    discord_server_admin?: false
  }
  @person %{person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f", created?: false, roles: []}
  @idempotency_key "discord-interaction:1300000000000000020"
  @submitted %{
    "title" => "Picnic by the lake",
    "description" => "Bring something to share.",
    "start" => "2027-03-14 19:30",
    "duration" => "2h30",
    "time_zone" => "Europe/Paris"
  }

  test "drafts the event the form asks for, for the acting Person, under the key" do
    event = drafted_event()

    expected_request = %{
      person_id: @person.person_id,
      member: @member,
      idempotency_key: @idempotency_key,
      drafted_again_from: nil,
      draft: %{
        title: "Picnic by the lake",
        description: "Bring something to share.",
        mode: :fixed_date,
        schedule: %{
          starts_at_local: "2027-03-14T19:30",
          duration_minutes: 150,
          time_zone: "Europe/Paris"
        }
      }
    }

    expect(Bot.ServerMock, :draft_event, fn ^expected_request -> {:ok, event} end)

    assert DraftEvent.run(Bot.ServerMock, input()) == {:ok, event}
  end

  # A call for interest form with an empty start and duration asks the
  # server for a draft with no schedule, the prefilled zone left aside.
  test "drafts a call for interest, with no schedule, from its form with no start and no duration" do
    event = drafted_event()
    submitted = %{@submitted | "start" => "", "duration" => ""}

    expected_draft = %{
      title: "Picnic by the lake",
      description: "Bring something to share.",
      mode: :call_for_interest,
      schedule: nil
    }

    expect(Bot.ServerMock, :draft_event, fn %{draft: ^expected_draft} -> {:ok, event} end)

    assert DraftEvent.run(
             Bot.ServerMock,
             input(%{mode: :call_for_interest, submitted: submitted})
           ) ==
             {:ok, event}
  end

  # The bot reads the form before it asks the server anything, so a
  # mistake in it is pointed out whether or not the Person was resolved.
  for {label, changes, expected_failure} <- [
        {"a start it cannot read", %{"start" => "14/03/2027 19:30"}, :invalid_start},
        {"a duration it cannot read", %{"duration" => "150"}, :invalid_duration}
      ] do
    test "drafts nothing for a form with #{label}, asking the server nothing" do
      submitted = Map.merge(@submitted, unquote(Macro.escape(changes)))

      assert DraftEvent.run(Bot.ServerMock, input(%{submitted: submitted})) ==
               {:error, unquote(expected_failure)}
    end
  end

  # The server client logged why; the member is told to try again.
  test "drafts nothing when the acting Person could not be resolved, asking the server nothing" do
    expected_failure = :person_unresolved

    assert DraftEvent.run(Bot.ServerMock, input(%{person: nil})) == {:error, expected_failure}
  end

  defp input(changes \\ %{}) do
    Map.merge(
      %{
        member: @member,
        person: @person,
        mode: :fixed_date,
        submitted: @submitted,
        idempotency_key: @idempotency_key,
        drafted_again_from: nil
      },
      changes
    )
  end

  defp drafted_event do
    %Event{
      event_id: "0193f1a2-7b3c-7def-8123-456789abcdef",
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "draft",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2027-03-14 18:30:00Z],
        ends_at: ~U[2027-03-14 21:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 150
      }
    }
  end
end
