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

  alias Bot.Discord.Domain.DateForm
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.PlaceForm
  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.DraftEventSubmission
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.ModalHandler
  alias Bot.Discord.Infrastructure.OpenDatePollSubmission
  alias Bot.Discord.Infrastructure.RescheduleSubmission
  alias Bot.Discord.Infrastructure.SetDateSubmission
  alias Bot.Discord.Infrastructure.SetPlaceSubmission
  alias Nostrum.Struct.Interaction

  @typedoc "Which `ModalHandler` answers the submissions of each action, and its tie to an event."
  @type routes :: CustomIdRouting.routes()

  # Each action's handler, and whether its forms carry an event ID
  # (:event) or not (:no_event). An action, once a form carrying it has
  # been opened, is never renamed, removed or given another meaning, its
  # tie to an event included: a member may have it open.
  @routes %{
    DraftEventForm.action(:fixed_date) => {DraftEventSubmission, :no_event},
    DraftEventForm.action(:call_for_interest) => {DraftEventSubmission, :no_event},
    DraftEventForm.draft_again_action(:fixed_date) => {DraftEventSubmission, :event},
    DraftEventForm.draft_again_action(:call_for_interest) => {DraftEventSubmission, :event},
    PlaceForm.action() => {SetPlaceSubmission, :event},
    DateForm.action() => {SetDateSubmission, :event},
    DateForm.reschedule_action() => {RescheduleSubmission, :event},
    DatePollForm.action() => {OpenDatePollSubmission, :event}
  }

  # Every handler is a ModalHandler, checked once every module is
  # compiled, as the button router checks its table.
  @after_verify __MODULE__

  @doc false
  @spec __after_verify__(module()) :: :ok
  def __after_verify__(_module) do
    for {_action, {handler, _event_tie}} <- @routes do
      InteractionHandling.ensure_handler!(handler, ModalHandler)
    end

    :ok
  end

  @doc "Each action's handler and its tie to an event, as the router routes them."
  @spec routes() :: routes()
  def routes, do: @routes

  @doc "Hands the submission `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: InteractionOutcome.t()
  def route(interaction, routes \\ @routes) do
    CustomIdRouting.route(interaction, routes, %{
      subject: "form submission",
      noun: "form",
      run: &InteractionHandling.run_modal/3
    })
  end
end
