defmodule Bot.Discord.Infrastructure.ButtonRouter do
  @moduledoc """
  Routes a button click to the handler of its action. The click's custom ID
  alone decides the route (see `Bot.Discord.Domain.ButtonId`): the bot
  holds no state, so a button posted before a restart works after it.

  Each handler in the route table is a
  `Bot.Discord.Infrastructure.ButtonHandler`, checked once the router is
  compiled, and the router runs the click through
  `Bot.Discord.Infrastructure.InteractionHandling`, which acknowledges it,
  resolves the acting Person and then calls the handler.

  A click it cannot route, because its custom ID is malformed, its action
  has no route, or what it carries disagrees with its action's tie, is
  answered privately that the button no
  longer works, and logged as a warning, without resolving the Person: no
  handler takes it (see `Bot.Discord.Infrastructure.CustomIdRouting`,
  which it shares with the form router). An answer Discord refuses, or
  whose call crashes, is logged as an error.
  """

  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Domain.EventList
  alias Bot.Discord.Domain.ModeChoice
  alias Bot.Discord.Domain.OverviewTab
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Domain.StatusCard
  alias Bot.Discord.Infrastructure.ButtonHandler
  alias Bot.Discord.Infrastructure.CancelEventButton
  alias Bot.Discord.Infrastructure.CloseDatePollButton
  alias Bot.Discord.Infrastructure.ConfirmAttendanceButton
  alias Bot.Discord.Infrastructure.ConfirmCancelEventButton
  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.DatesTabButton
  alias Bot.Discord.Infrastructure.DeclareInterestButton
  alias Bot.Discord.Infrastructure.DeclineParticipationButton
  alias Bot.Discord.Infrastructure.DraftAgainButton
  alias Bot.Discord.Infrastructure.EventListButton
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.KeepEventButton
  alias Bot.Discord.Infrastructure.ModeButton
  alias Bot.Discord.Infrastructure.NewEventButton
  alias Bot.Discord.Infrastructure.OpenDatePollButton
  alias Bot.Discord.Infrastructure.OpenDatesTabButton
  alias Bot.Discord.Infrastructure.OpenEventViewButton
  alias Bot.Discord.Infrastructure.OpenSetupCardButton
  alias Bot.Discord.Infrastructure.PickDateButton
  alias Bot.Discord.Infrastructure.PingButton
  alias Bot.Discord.Infrastructure.PublishEventButton
  alias Bot.Discord.Infrastructure.RefreshEventViewButton
  alias Bot.Discord.Infrastructure.RefreshSetupCardButton
  alias Bot.Discord.Infrastructure.SetDateButton
  alias Bot.Discord.Infrastructure.SetPlaceButton
  alias Bot.Discord.Infrastructure.StartHereButtons
  alias Bot.Discord.Infrastructure.WithdrawParticipationButton
  alias Nostrum.Struct.Interaction

  @typedoc """
  Whether an action's buttons are tied to an event, and so carry its ID in
  their custom ID (`<action>:<event_id>`), or to none (`<action>`), or to
  an event and the number of the date they were drawn for
  (`<action>:<event_id>:<schedule_event_version>`, or `<action>:<event_id>`
  when drawn for none), or to an event and the date poll they were drawn
  for (`<action>:<event_id>:<date_poll_id>`).
  """
  @type event_tie :: CustomIdRouting.event_tie()

  @typedoc "Which `ButtonHandler` answers the clicks of each action, and its tie."
  @type routes :: %{String.t() => {module(), event_tie()}}

  # Each action's handler, and whether its buttons carry an event ID
  # (:event) or not (:no_event), or an event ID and, when drawn for a
  # scheduled event's date, its number (:event_and_date: Going and Can't
  # make it, whose buttons posted before the number existed carry none and
  # still work), or an event ID and the ID of the date poll it was drawn for
  # (:event_and_date_poll: Close poll). A click whose custom ID disagrees with its
  # action's tie is answered that the button no longer works, so a handler
  # gets an event ID exactly when it expects one.
  #
  # An action, once a button carrying it has been posted, is never renamed,
  # removed or given another meaning, and its tie to an event is only ever
  # widened compatibly, to one that still accepts every custom ID posted
  # under the old one, as `:event_and_date` widened `:event` for Going and
  # Can't make it: Discord keeps the buttons already posted (see the
  # README's "Buttons").
  @routes %{
    "ping" => {PingButton, :no_event},
    StartHere.new_event_action() => {NewEventButton, :no_event},
    ModeChoice.action(:fixed_date) => {ModeButton, :no_event},
    ModeChoice.action(:call_for_interest) => {ModeButton, :no_event},
    StartHere.my_to_do_list_action() => {StartHereButtons, :no_event},
    SetupCard.refresh_action() => {RefreshSetupCardButton, :event},
    SetupCard.publish_action() => {PublishEventButton, :event},
    SetupCard.draft_again_action() => {DraftAgainButton, :event},
    SetupCard.set_place_action() => {SetPlaceButton, :event},
    SetupCard.set_date_action() => {SetDateButton, :event},
    SetupCard.reschedule_action() => {SetDateButton, :event},
    SetupCard.open_date_poll_action() => {OpenDatePollButton, :event},
    SetupCard.pick_date_action() => {PickDateButton, :event},
    SetupCard.close_date_poll_action() => {CloseDatePollButton, :event_and_date_poll},
    DatePollForm.again_action() => {OpenDatePollButton, :event},
    SetupCard.cancel_action() => {CancelEventButton, :event},
    SetupCard.confirm_cancel_action() => {ConfirmCancelEventButton, :event},
    SetupCard.confirm_cancel_draft_action() => {ConfirmCancelEventButton, :event},
    SetupCard.keep_action() => {KeepEventButton, :event},
    StatusCard.declare_interest_action() => {DeclareInterestButton, :event},
    StatusCard.confirm_attendance_action() => {ConfirmAttendanceButton, :event_and_date},
    StatusCard.decline_participation_action() => {DeclineParticipationButton, :event_and_date},
    StatusCard.open_event_view_action() => {OpenEventViewButton, :event},
    StatusCard.open_dates_tab_action() => {OpenDatesTabButton, :event},
    OverviewTab.refresh_action() => {RefreshEventViewButton, :event},
    OverviewTab.withdraw_action() => {WithdrawParticipationButton, :event},
    OverviewTab.open_setup_card_action() => {OpenSetupCardButton, :event},
    DatesTab.open_action() => {DatesTabButton, :event},
    DatesTab.refresh_action() => {DatesTabButton, :event},
    DatesTab.overview_action() => {RefreshEventViewButton, :event},
    EventList.newer_action() => {EventListButton, :event},
    EventList.older_action() => {EventListButton, :event},
    EventList.refresh_action() => {EventListButton, :no_event}
  }

  # Every handler is a ButtonHandler, which the router runs through
  # InteractionHandling, which acknowledges the click and resolves the
  # acting Person before it calls the handler. A module that is no
  # ButtonHandler fails the build: __after_verify__/1 checks the table
  # once every module is compiled, which, unlike a check in the module
  # body, does not make the router recompile whenever a handler or what it
  # calls changes.
  @after_verify __MODULE__

  @doc false
  @spec __after_verify__(module()) :: :ok
  def __after_verify__(_module) do
    for {_action, {handler, _event_tie}} <- @routes do
      InteractionHandling.ensure_handler!(handler, ButtonHandler)
    end

    :ok
  end

  @doc "Each action's handler and its tie to an event, as the router routes them."
  @spec routes() :: routes()
  def routes, do: @routes

  @doc "Hands the click `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: InteractionOutcome.t()
  def route(interaction, routes \\ @routes) do
    CustomIdRouting.route(interaction, routes, %{
      subject: "button interaction",
      noun: "button",
      run: &InteractionHandling.run_button/3
    })
  end
end
