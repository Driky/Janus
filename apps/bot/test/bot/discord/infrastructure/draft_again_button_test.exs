defmodule Bot.Discord.Infrastructure.DraftAgainButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @user_id "80351110224678912"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "draft_again:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub_guild_without_admin_rights()
  end

  # Discord opens a form only as the click's first answer (interaction
  # response type 9), within its 3 seconds, so the draft is read before
  # that, and the Person is resolved only after. The start is left for
  # the member to type: the draft's has passed.
  test "opens the New event form prefilled from the draft, its start left empty" do
    interaction = button_interaction(@custom_id)
    test_pid = self()

    expected_values = %{
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "start" => nil,
      "duration" => "2h30",
      "time_zone" => "Europe/Paris"
    }

    expect(Bot.ServerMock, :draft_again_defaults, fn @user_id, @event_id ->
      {:ok,
       %{
         title: "Picnic by the lake",
         description: "Bring something to share.",
         duration_minutes: 150,
         time_zone: "Europe/Paris"
       }}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    capture_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{type: 9, data: %{custom_id: "draft_event", title: "New event"} = form}}

    assert input_values(form) == expected_values
  end

  defp input_values(form) do
    for %{components: [input]} <- form.components,
        into: %{},
        do: {input.custom_id, Map.get(input, :value)}
  end
end
