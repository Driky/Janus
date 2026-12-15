defmodule Bot.Discord.Infrastructure.CustomIdRouting do
  @moduledoc """
  Routes an interaction by its custom ID, the one thing Discord hands back
  of a button the bot posted, a form it opened or a dropdown it posted,
  for `Bot.Discord.Infrastructure.ButtonRouter` (clicks),
  `Bot.Discord.Infrastructure.ModalRouter` (form submissions) and
  `Bot.Discord.Infrastructure.SelectRouter` (picks in a dropdown). The custom
  ID is decoded as a `Bot.Discord.Domain.ButtonId`, its action looked up in
  the router's table, and its event ID checked against the route's tie to
  an event; then the router's runner hands it to the handler through
  `Bot.Discord.Infrastructure.InteractionHandling`.

  An interaction it cannot route, because its custom ID is malformed, its
  action has no route, or it carries an event ID its action does not take
  or lacks one its action needs, or the number of a date its action does
  not take, or a date poll's ID its action does not take or lacks one its
  action needs, is answered privately that the button,
  form or dropdown no longer works, and logged as a warning, without resolving the
  Person: no handler takes it. An answer Discord refuses, or whose call
  crashes, is logged as an error.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Bot.Discord.Infrastructure.PrivateAnswer
  alias Nostrum.Struct.Interaction

  require Logger

  @typedoc """
  Whether an action's custom IDs carry an event ID (`:event`) or not
  (`:no_event`), or an event ID and, when drawn for the date of a
  scheduled event, the number of that date, with or without it
  (`:event_and_date`: Going and Can't make it, whose buttons drawn before
  the number existed, or for an event not scheduled, carry none), or an
  event ID and the ID of the date poll they were drawn for, always
  (`:event_and_date_poll`: Close poll).
  """
  @type event_tie :: :event | :no_event | :event_and_date | :event_and_date_poll

  @typedoc "The handler of each action, and its tie to an event."
  @type routes :: %{String.t() => {module(), event_tie()}}

  @typedoc """
  What is routed: the interaction's name in the log (`"button interaction"`,
  `"form submission"`), what the member is told no longer works
  (`"button"`, `"form"`), and the runner that hands it to a handler.
  """
  @type kind :: %{
          subject: String.t(),
          noun: String.t(),
          run: (module(), Interaction.t(), ButtonId.t() -> InteractionOutcome.t())
        }

  @doc """
  Hands `interaction` to the handler of its action in `routes`, as `kind`
  says, and returns how it ended.
  """
  @spec route(Interaction.t(), routes(), kind()) :: InteractionOutcome.t()
  def route(interaction, routes, kind) do
    with {:ok, custom_id} <- ButtonId.decode(interaction.data.custom_id),
         {:ok, {handler, event_tie}} <- fetch_route(routes, ButtonId.action(custom_id)),
         :ok <- check_event_tie(event_tie, ButtonId.event_id(custom_id)),
         :ok <- check_date_tie(event_tie, ButtonId.schedule_event_version(custom_id)),
         :ok <- check_date_poll_tie(event_tie, ButtonId.date_poll_id(custom_id)) do
      kind.run.(handler, interaction, custom_id)
    else
      {:error, reason} -> answer_no_longer_works(interaction, reason, kind)
    end
  end

  @doc """
  The answer, seen only by the member who acted (interaction response type
  4, message flag EPHEMERAL), that the `noun` (`"button"`, `"form"`) they
  used no longer works. A handler whose button no longer leads anywhere,
  such as Draft again on a draft gone or published since, answers with it
  too.
  """
  @spec no_longer_works(String.t()) :: PrivateAnswer.t()
  def no_longer_works(noun), do: PrivateAnswer.response("This #{noun} no longer works.")

  defp fetch_route(routes, action) do
    case Map.fetch(routes, action) do
      {:ok, route} -> {:ok, route}
      :error -> {:error, :unknown_action}
    end
  end

  # The bot never posts a custom ID whose event ID disagrees with its
  # action's tie, so its handler never gets one.
  defp check_event_tie(:no_event, nil = _event_id), do: :ok
  defp check_event_tie(:no_event, _event_id), do: {:error, :unexpected_event_id}

  defp check_event_tie(_tie, nil = _event_id), do: {:error, :missing_event_id}
  defp check_event_tie(_tie, _event_id), do: :ok

  # Only an action drawn for a date takes its number, so a handler that
  # expects none never gets one.
  defp check_date_tie(:event_and_date, _schedule_event_version), do: :ok
  defp check_date_tie(_tie, nil = _schedule_event_version), do: :ok

  defp check_date_tie(_tie, _schedule_event_version),
    do: {:error, :unexpected_schedule_event_version}

  # An action drawn for a date poll always names it, and no other does.
  defp check_date_poll_tie(:event_and_date_poll, nil = _date_poll_id),
    do: {:error, :missing_date_poll_id}

  defp check_date_poll_tie(:event_and_date_poll, _date_poll_id), do: :ok
  defp check_date_poll_tie(_tie, nil = _date_poll_id), do: :ok
  defp check_date_poll_tie(_tie, _date_poll_id), do: {:error, :unexpected_date_poll_id}

  defp answer_no_longer_works(interaction, reason, kind) do
    # Discord caps a custom ID at 100 characters; the gateway's word is not
    # taken for it, so the log gets at most that much of one.
    custom_id = inspect(interaction.data.custom_id, printable_limit: 100, limit: 10)

    Logger.warning(
      "The #{kind.subject} #{interaction.id} cannot be routed, so it is answered that the " <>
        "#{kind.noun} no longer works: custom ID #{custom_id} (#{reason})."
    )

    case send_no_longer_works(interaction, kind) do
      :ok ->
        {:refused, reason}

      {:not_answered, why} ->
        Logger.error(
          "Could not answer the #{kind.subject} #{interaction.id} that the #{kind.noun} " <>
            "no longer works: #{why}"
        )

        {:not_acknowledged, :discord_call_failed}
    end
  end

  # Discord may refuse the answer, and the call may also exit, as one to
  # Nostrum's rate limiter timing out does, so a crash is caught as a
  # handler's is and logged as an answer not given.
  defp send_no_longer_works(interaction, kind) do
    case discord_api().create_interaction_response(interaction, no_longer_works(kind.noun)) do
      {:error, reason} -> {:not_answered, inspect(reason)}
      _answered -> :ok
    end
  catch
    kind, reason ->
      {:not_answered, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
