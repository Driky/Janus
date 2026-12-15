defmodule Bot.Discord.Infrastructure.SelectRouter do
  @moduledoc """
  Routes a pick in a dropdown (a string select) to the handler of its
  action. The dropdown's custom ID alone decides the route, in the format
  of a button's (see `Bot.Discord.Domain.ButtonId`): the bot holds no
  state, so a dropdown posted before a restart works after it.

  Each handler in the route table is a
  `Bot.Discord.Infrastructure.SelectHandler`, checked once the router is
  compiled, and the router runs the pick through
  `Bot.Discord.Infrastructure.InteractionHandling`, which acknowledges it,
  resolves the acting Person and then calls the handler.

  A pick it cannot route, as `Bot.Discord.Infrastructure.CustomIdRouting`
  decides it, is answered privately that the dropdown no longer works,
  and logged as a warning.
  """

  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.PickDateChoice
  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.OpenListedEventSelect
  alias Bot.Discord.Infrastructure.PickDateSelect
  alias Bot.Discord.Infrastructure.SelectHandler
  alias Bot.Discord.Infrastructure.VoteOnDatesSelect
  alias Nostrum.Struct.Interaction

  @typedoc "Which `SelectHandler` answers the picks of each action, and its tie to an event."
  @type routes :: CustomIdRouting.routes()

  # Each action's handler, and whether its dropdowns carry an event ID
  # (:event) or not (:no_event). An action, once a dropdown carrying it
  # has been posted, is never renamed, removed or given another meaning,
  # its tie to an event included: Discord keeps the dropdowns already
  # posted (see the README's "Buttons").
  @routes %{
    EventList.open_action() => {OpenListedEventSelect, :no_event},
    DatesTab.vote_action() => {VoteOnDatesSelect, :event},
    PickDateChoice.pick_action() => {PickDateSelect, :event}
  }

  # Every handler is a SelectHandler, checked once every module is
  # compiled, as the button router checks its table.
  @after_verify __MODULE__

  @doc false
  @spec __after_verify__(module()) :: :ok
  def __after_verify__(_module) do
    for {_action, {handler, _event_tie}} <- @routes do
      InteractionHandling.ensure_handler!(handler, SelectHandler)
    end

    :ok
  end

  @doc "Each action's handler and its tie to an event, as the router routes them."
  @spec routes() :: routes()
  def routes, do: @routes

  @doc "Hands the pick `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: InteractionOutcome.t()
  def route(interaction, routes \\ @routes) do
    CustomIdRouting.route(interaction, routes, %{
      subject: "dropdown interaction",
      noun: "dropdown",
      run: &InteractionHandling.run_select/3
    })
  end
end
