defmodule Bot.Discord.Infrastructure.ModalRouter do
  @moduledoc """
  Routes a form's submission (a modal submit interaction) to the handler of
  its action. The form's custom ID alone decides the route, in the format
  of a button's (see `Bot.Discord.Domain.ButtonId`): the bot holds no
  state, so a form a member had open across a restart works after it.

  Each handler in the route table is a
  `Bot.Discord.Infrastructure.ModalHandler`, checked once the router is
  compiled, and the router runs the submission through
  `Bot.Discord.Infrastructure.InteractionHandling`, which acknowledges it,
  resolves the acting Person and then calls the handler.

  A submission it cannot route, as `Bot.Discord.Infrastructure.CustomIdRouting`
  decides it, is answered privately that the form no longer works, and
  logged as a warning.
  """

  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Nostrum.Struct.Interaction

  @typedoc "Which `ModalHandler` answers the submissions of each action, and its tie to an event."
  @type routes :: CustomIdRouting.routes()

  @routes %{}

  @doc "Each action's handler and its tie to an event, as the router routes them."
  @spec routes() :: routes()
  def routes, do: @routes

  @doc "Hands the submission `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: :ok
  def route(interaction, routes \\ @routes) do
    CustomIdRouting.route(interaction, routes, %{
      subject: "form submission",
      noun: "form",
      run: &InteractionHandling.run_modal/3
    })
  end
end
