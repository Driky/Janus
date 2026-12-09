defmodule Bot.Discord.Infrastructure.StartHereButtons do
  @moduledoc """
  The handler of the clicks on the Start here post's My to-do list button
  (its action is `Bot.Discord.Domain.StartHere`'s), until the story that
  opens the to-do list replaces it, keeping the action. The New event
  button has its own handler, `Bot.Discord.Infrastructure.NewEventButton`.
  Its acknowledgement is the whole answer: a private message, honest that
  what the button opens is not ready yet, rather than that the button no
  longer works. Then, like every interaction, the click resolves the
  acting Person (see `Bot.Discord.Infrastructure.InteractionHandling`),
  and the handler has nothing left to do. The click ends `{:refused,
  :not_ready}`, so the interaction log tells it from work done. An answer Discord refuses is
  logged as an error, and the click goes no further.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.StartHere

  # Each action's answer.
  @answers %{
    StartHere.my_to_do_list_action() =>
      "Your to-do list is not ready yet. It is coming in a next version of Janus."
  }

  # Seen only by the member who clicked (interaction response type 4,
  # message flag EPHEMERAL).
  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, button_id) do
    content = Map.fetch!(@answers, ButtonId.action(button_id))
    {:answered, %{type: 4, data: %{content: content, flags: 64}}, {:refused, :not_ready}}
  end
end
