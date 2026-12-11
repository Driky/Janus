defmodule Bot.Discord.Infrastructure.DraftAgainButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ButtonRouter
  alias Bot.Discord.Infrastructure.CustomIdRouting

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
  # the member to type: the draft's has passed. The form is tied to the
  # draft, so a refused submission's Try again drafts again from it.
  test "opens the New event form prefilled from the draft, its start left empty, under the Draft again form's custom ID" do
    interaction = button_interaction(@custom_id)
    expected_form_id = "draft_again:#{@event_id}"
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
         mode: :fixed_date,
         duration_minutes: 150,
         time_zone: "Europe/Paris"
       }}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{type: 9, data: %{custom_id: ^expected_form_id, title: "New event"} = form}}

    assert input_values(form) == expected_values
    assert ended == :done
  end

  # Drafting again keeps the draft's mode: a call for interest's tentative
  # start that has passed is offered Draft again too, and the form is the
  # Call for interest form, prefilled from the draft, its start left
  # empty, under its own custom ID tied to the draft.
  test "opens the Call for interest form for a call for interest, prefilled from it, its start left empty, under its own Draft again custom ID" do
    interaction = button_interaction(@custom_id)
    expected_form_id = "draft_again_call_for_interest:#{@event_id}"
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
         mode: :call_for_interest,
         duration_minutes: 150,
         time_zone: "Europe/Paris"
       }}
    end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:answered, response})
      {:ok}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:answered,
                     %{
                       type: 9,
                       data: %{custom_id: ^expected_form_id, title: "Call for interest"} = form
                     }}

    assert {input_values(form), ended} == {expected_values, :done}
  end

  # A draft the member may not see (gone, or one they do not organize,
  # which the server does not tell apart), or one published or cancelled
  # since: the button leads nowhere any more, as one whose action is gone.
  for {label, reason} <- [
        {"a draft the member may not see", :not_found},
        {"an event that is no longer a draft", :not_a_draft}
      ] do
    test "answers privately that the button no longer works for #{label}, opening no form, and ends the click refused" do
      interaction = button_interaction(@custom_id)
      expected_response = CustomIdRouting.no_longer_works("button")
      test_pid = self()

      expect(Bot.ServerMock, :draft_again_defaults, fn @user_id, @event_id ->
        {:error, unquote(reason)}
      end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, ^expected_response}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # The form cannot open without the draft it is prefilled from, so the
  # click is answered privately instead, saying why, since only an outage
  # passes on its own. The server client logs a failed call; a crash is
  # logged here.
  for {label, server_behavior, reason} <- [
        {"the server cannot be reached", :unavailable, :unavailable},
        {"the server refuses the request", :rejected, :rejected},
        {"reading the draft crashes", :crashes, :crashed}
      ] do
    test "answers privately why the form could not be opened when #{label}, and ends the click refused" do
      interaction = button_interaction(@custom_id)

      expected_response = %{
        type: 4,
        data: %{content: SetupCard.draft_again_failure(unquote(reason)), flags: 64}
      }

      test_pid = self()

      stub(Bot.ServerMock, :draft_again_defaults, fn _user_id, _event_id ->
        defaults(unquote(server_behavior))
      end)

      expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
        send(test_pid, {:answered, response})
        {:ok}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:answered, ^expected_response}
      assert ended == {:refused, unquote(reason)}
    end
  end

  defp defaults(:crashes), do: raise(ArgumentError, "bad port")
  defp defaults(reason), do: {:error, reason}

  defp input_values(form) do
    for %{components: [input]} <- form.components,
        into: %{},
        do: {input.custom_id, Map.get(input, :value)}
  end
end
