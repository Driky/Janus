defmodule Bot.Discord.Domain.StatusCardTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.StatusCard

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  test "titles the post with the event's title" do
    expected_title = "Picnic by the lake"

    assert StatusCard.post_title(event()) == expected_title
  end

  # The server caps a title at 100 graphemes, which can be more characters
  # than the 100 Discord takes in a post's name: an accented letter written
  # as a letter and a combining accent is one grapheme and two characters.
  # The cut never splits a grapheme.
  test "cuts a title Discord would refuse as a post name to its first 100 characters, whole graphemes only" do
    accented = "e\u0301"
    title = String.duplicate(accented, 100)
    expected_title = String.duplicate(accented, 50)

    assert StatusCard.post_title(event(%{title: title})) == expected_title
  end

  defp event(changes \\ %{}) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "scheduled",
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        },
        discord_server_id: "1100000000000000001",
        forum_post: %EventForumPost{forum_channel_id: "1578694137836732426", post_id: nil},
        organizers: [
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f",
            display_name: "Ada",
            discord_user_id: "80351110224678912"
          }
        ]
      },
      changes
    )
  end
end
