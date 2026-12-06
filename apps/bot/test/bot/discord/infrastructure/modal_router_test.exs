defmodule Bot.Discord.Infrastructure.ModalRouterTest do
  use ExUnit.Case, async: true

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ModalRouter

  setup :verify_on_exit!

  # A form's custom ID is an action, as a button's is: nothing else
  # decides where its submission goes, so a form a member had open across
  # a restart reaches the same handler after it.
  test "routes a submission to its action's handler" do
    routes = %{"draft_event" => {Bot.ModalHandlerMock, :no_event}}
    {:ok, expected_modal_id} = ButtonId.new("draft_event")
    interaction = modal_submit_interaction("draft_event")
    test_pid = self()

    stub_guild_without_admin_rights()
    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _ -> {:ok} end)
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :not_under_test} end)
    stub(Bot.ModalHandlerMock, :acknowledgement, fn _interaction, _modal_id -> %{type: 5} end)

    stub(Bot.ModalHandlerMock, :handle, fn received_interaction, modal_id, _resolution ->
      send(test_pid, {:handled, received_interaction, modal_id})
      :ok
    end)

    capture_click_log(fn -> ModalRouter.route(interaction, routes) end)

    assert_received {:handled, ^interaction, ^expected_modal_id}
  end
end
