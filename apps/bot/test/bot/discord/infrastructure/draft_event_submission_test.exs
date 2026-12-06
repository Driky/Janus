defmodule Bot.Discord.Infrastructure.DraftEventSubmissionTest do
  # Not async: capture_click_log/1 fails on any handler crash it captures,
  # and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.ModalRouter

  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  @submitted %{
    "title" => "Picnic by the lake",
    "description" => "Bring something to share.",
    "start" => "2026-12-12 19:00",
    "duration" => "3h",
    "time_zone" => "Europe/Paris"
  }

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # Drafting asks the server, which may take its timeout and a retry, so
  # the submission is acknowledged with a reply only the member sees, the
  # bot thinking (type 5, flag 64), then edited.
  test "acknowledges the submission with a private deferred reply" do
    interaction = modal_submit_interaction("draft_event", @submitted)
    expected_response = %{type: 5, data: %{flags: 64}}
    test_pid = self()

    stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, drafted_event()} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    capture_click_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_response}
  end

  # The submission's interaction ID is the key: a retry of the same
  # submission drafts once, and another submission is another draft.
  test "drafts the event for the acting Person, under the submission's key, and edits the reply into its setup card" do
    interaction = modal_submit_interaction("draft_event", @submitted)
    expected_key = "discord-interaction:#{interaction.id}"
    test_pid = self()

    expected_card = %{
      content: "",
      embeds: [
        %{
          title: "Picnic by the lake",
          description: "Bring something to share.",
          fields: [
            %{
              name: "When",
              value:
                "Sat 12 Dec 2026, 19:00 to 22:00, Europe/Paris\n" <>
                  "In your time zone: <t:1797098400:F> (<t:1797098400:R>)"
            },
            %{name: "Duration", value: "3 hours"}
          ],
          footer: %{text: "Draft: only its organizers see it until it is published."}
        }
      ],
      components: [
        %{
          type: 1,
          components: [
            %{type: 2, style: 2, label: "Refresh", custom_id: "refresh_setup_card:#{@event_id}"}
          ]
        }
      ]
    }

    expect(Bot.ServerMock, :draft_event, fn request ->
      send(test_pid, {:drafted, request.person_id, request.idempotency_key})
      {:ok, drafted_event()}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    capture_click_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:drafted, @person_id, ^expected_key}
    assert_received {:edited, ^expected_card}
  end

  defp drafted_event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "draft",
      schedule: %EventSchedule{
        starts_at: ~U[2026-12-12 18:00:00Z],
        ends_at: ~U[2026-12-12 21:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      }
    }
  end
end
