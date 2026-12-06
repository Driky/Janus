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
  has no route, or it carries an event ID its action does not take or
  lacks one its action needs, is answered privately that the button no
  longer works, and logged as a warning, without resolving the Person: no
  handler takes it. An answer Discord refuses, or whose call crashes, is
  logged as an error.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Infrastructure.ButtonHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.NewEventButton
  alias Bot.Discord.Infrastructure.PingButton
  alias Bot.Discord.Infrastructure.StartHereButtons
  alias Nostrum.Struct.Interaction

  require Logger

  @typedoc """
  Whether an action's buttons are tied to an event, and so carry its ID in
  their custom ID (`<action>:<event_id>`), or to none (`<action>`).
  """
  @type event_tie :: :event | :no_event

  @typedoc "Which `ButtonHandler` answers the clicks of each action, and its tie."
  @type routes :: %{String.t() => {module(), event_tie()}}

  # Each action's handler, and whether its buttons carry an event ID
  # (:event) or not (:no_event). A click whose custom ID disagrees with its
  # action's tie is answered that the button no longer works, so a handler
  # gets an event ID exactly when it expects one.
  #
  # An action, once a button carrying it has been posted, is never renamed,
  # removed or given another meaning, its tie to an event included: Discord
  # keeps the buttons already posted (see the README's "Buttons").
  @routes %{
    "ping" => {PingButton, :no_event},
    StartHere.new_event_action() => {NewEventButton, :no_event},
    StartHere.my_to_do_list_action() => {StartHereButtons, :no_event}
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

  # Seen only by the member who clicked (interaction response type 4,
  # message flag EPHEMERAL).
  @no_longer_works_response %{
    type: 4,
    data: %{content: "This button no longer works.", flags: 64}
  }

  @doc "Each action's handler and its tie to an event, as the router routes them."
  @spec routes() :: routes()
  def routes, do: @routes

  @doc "Hands the click `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: :ok
  def route(interaction, routes \\ @routes) do
    with {:ok, button_id} <- ButtonId.decode(interaction.data.custom_id),
         {:ok, {handler, event_tie}} <- fetch_route(routes, ButtonId.action(button_id)),
         :ok <- check_event_tie(event_tie, ButtonId.event_id(button_id)) do
      InteractionHandling.run_button(handler, interaction, button_id)
    else
      {:error, reason} -> answer_no_longer_works(interaction, reason)
    end
  end

  defp fetch_route(routes, action) do
    case Map.fetch(routes, action) do
      {:ok, route} -> {:ok, route}
      :error -> {:error, :unknown_action}
    end
  end

  # The bot never posts a button whose event ID disagrees with its action's
  # tie, so its handler never gets one.
  defp check_event_tie(:no_event, nil = _event_id), do: :ok
  defp check_event_tie(:no_event, _event_id), do: {:error, :unexpected_event_id}
  defp check_event_tie(:event, nil = _event_id), do: {:error, :missing_event_id}
  defp check_event_tie(:event, _event_id), do: :ok

  defp answer_no_longer_works(interaction, reason) do
    # Discord caps a custom ID at 100 characters; the gateway's word is not
    # taken for it, so the log gets at most that much of one.
    custom_id = inspect(interaction.data.custom_id, printable_limit: 100, limit: 10)

    Logger.warning(
      "The button interaction #{interaction.id} cannot be routed, so it is answered that the " <>
        "button no longer works: custom ID #{custom_id} (#{reason})."
    )

    case send_no_longer_works(interaction) do
      :ok ->
        :ok

      {:not_answered, why} ->
        Logger.error(
          "Could not answer the button interaction #{interaction.id} that the button " <>
            "no longer works: #{why}"
        )
    end
  end

  # Discord may refuse the answer, and the call may also exit, as one to
  # Nostrum's rate limiter timing out does, so a crash is caught as a
  # handler's is and logged as an answer not given.
  defp send_no_longer_works(interaction) do
    case discord_api().create_interaction_response(interaction, @no_longer_works_response) do
      {:error, reason} -> {:not_answered, inspect(reason)}
      _answered -> :ok
    end
  catch
    kind, reason ->
      {:not_answered, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
