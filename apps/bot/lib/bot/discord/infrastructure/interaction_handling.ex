defmodule Bot.Discord.Infrastructure.InteractionHandling do
  @moduledoc """
  Runs an interaction through its handler, in the one order every
  interaction follows: it acknowledges the interaction with the response
  the handler gives, then resolves the Person behind the member who acts
  (`Bot.Discord.Infrastructure.ActingPerson`), then hands the handler that
  resolution to do its work. Discord drops an interaction not acknowledged
  within 3 seconds, and resolving the Person can take up to the server's
  timeout, so the acknowledgement comes first; a handler that needs the
  member, as `/setup` does, gets it as an argument, so its work comes last.
  An acknowledgement that is the whole answer, a form that opens or a
  private message, still resolves the Person (a member's first interaction
  registers them), but has no work to call. An autocomplete of a command's
  option (`run_autocomplete/3`) is the one exception: Discord sends one on
  each keystroke, and its choices, sent as its one response, are its
  acknowledgement and its whole answer, with no Person resolved, which
  would register Persons and write to the server per key, while the
  command's own run resolves the Person anyway.

  The button router (`run_button/3`), the form router (`run_modal/3`),
  the dropdown router (`run_select/3`) and the consumer (`run_command/3`,
  and `run_autocomplete/3`) call it, each with a handler from its table:
  a `Bot.Discord.Infrastructure.ButtonHandler`, a
  `Bot.Discord.Infrastructure.ModalHandler`, a
  `Bot.Discord.Infrastructure.SelectHandler` or a
  `Bot.Discord.Infrastructure.CommandHandler`, which gives only its
  acknowledgement and its work. An acknowledgement may read what it needs
  to build itself, as the New event button reads the time zone that
  prefills its form, with a timeout that leaves it within Discord's 3
  seconds; such a read has no side effect and is not the resolution of
  the acting Person, which still comes after the acknowledgement, here.
  Three guards keep every interaction on this path, each catching its own
  mistake:

    * the build checks each table once it is compiled
      (`ensure_handler!/2`, and for commands
      `Bot.Discord.Infrastructure.CommandHandler.ensure_distinct_names!/1`),
      so a table naming a module without its behaviour, or two handlers
      of one command, fails `mix compile`;
    * the table walk test feeds the consumer a click, a form submission,
      a pick in a dropdown or a command for every handler of the four
      tables and traces that it is acknowledged,
      then resolves the Person, then reaches the handler, and an
      autocomplete of every option marked for one and traces that it is
      answered alone, so a consumer or router change that takes an
      interaction off this path fails it;
    * the caller test reads the bot's compiled code, `apply/3` of a
      literal function name included, and fails when any module but
      this one calls `ActingPerson.resolve/1`, any but `ActingPerson`
      runs the use case behind it, any but that use case calls the
      server port's `resolve_person`, any but this one and the custom ID
      routing the button, form and dropdown routers share (its "no
      longer works" answer) sends an interaction response, Nostrum's own call being
      made by the Discord API's adapter alone, or any module calls a
      table handler's callbacks by name, its autocomplete included. A call to `resolve/1`,
      `resolve_person` or `create_interaction_response` through a module
      held in a variable is matched by its function's name alone, and one
      to a handler's callback that way is not seen.

  An acknowledgement Discord refuses, or whose call raises, exits or
  throws, is logged as an error, and the interaction goes no further: no
  Person is resolved and the handler is not called. A handler whose
  acknowledgement callback crashes is logged as a crashed handler, and the
  interaction goes no further either: nothing is sent to Discord. A
  failed resolution is logged by `ActingPerson`, and the handler gets it
  all the same. A handler that crashes is logged as an error, without
  the arguments its stack frames carry (see
  `Bot.Discord.Infrastructure.Crash`), and nothing more is answered,
  since the handler may have edited its response before it crashed. The
  lines name the interaction, and a click's action:
  `The handler of the button interaction ... (action ping) crashed: ...`,
  `Could not acknowledge the /ping interaction ...: ...`.

  Each run returns how the interaction ended, a
  `Bot.Discord.Infrastructure.InteractionOutcome`: the answer its
  acknowledgement or its work gave, `{:not_acknowledged,
  :discord_call_failed}` when the acknowledgement failed, or `{:crashed,
  :acknowledgement | :work}` when the handler crashed.
  `Bot.Discord.Infrastructure.InteractionLog` logs it.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  require Logger

  @typedoc """
  What a handler's acknowledgement callback gives: the interaction
  response to send first, within Discord's 3 seconds, and whether the
  handler's work answers later (`{:answer_later, response}`, a deferred
  reply or update its work edits, or an update of the message the
  interaction came from that its work follows up), or the response is
  the whole answer
  (`{:answered, response, answer}`, a form that opens or a private
  message), with how it answered. The handler's work is not called after
  a whole answer.
  """
  @type acknowledgement ::
          {:answer_later, map()} | {:answered, map(), InteractionOutcome.answer()}

  @doc "Runs the button click `interaction`, on `button_id`, through its `handler`."
  @spec run_button(module(), Interaction.t(), ButtonId.t()) :: InteractionOutcome.t()
  def run_button(handler, interaction, button_id) do
    action = ButtonId.action(button_id)

    run(
      interaction,
      "button interaction #{interaction.id} (action #{action})",
      fn -> handler.acknowledgement(interaction, button_id) end,
      fn resolution -> handler.handle(interaction, button_id, resolution) end
    )
  end

  @doc """
  Runs the pick `interaction` in a dropdown, on `select_id`, through its
  `handler`.
  """
  @spec run_select(module(), Interaction.t(), ButtonId.t()) :: InteractionOutcome.t()
  def run_select(handler, interaction, select_id) do
    action = ButtonId.action(select_id)

    run(
      interaction,
      "dropdown interaction #{interaction.id} (action #{action})",
      fn -> handler.acknowledgement(interaction, select_id) end,
      fn resolution -> handler.handle(interaction, select_id, resolution) end
    )
  end

  @doc """
  Runs the form submission `interaction`, on the form `modal_id`, through
  its `handler`.
  """
  @spec run_modal(module(), Interaction.t(), ButtonId.t()) :: InteractionOutcome.t()
  def run_modal(handler, interaction, modal_id) do
    action = ButtonId.action(modal_id)

    run(
      interaction,
      "form submission #{interaction.id} (action #{action})",
      fn -> handler.acknowledgement(interaction, modal_id) end,
      fn resolution -> handler.handle(interaction, modal_id, resolution) end
    )
  end

  @doc """
  Runs the slash command `interaction`, of the command `name`, through its
  `handler`. The consumer finds the handler by the command it declares,
  reading each table handler's `definition/0` before anything is sent to
  Discord, and passes the name it matched, so the runner itself calls
  nothing of the handler but its acknowledgement callback before the
  acknowledgement is sent.
  """
  @spec run_command(module(), Interaction.t(), String.t()) :: InteractionOutcome.t()
  def run_command(handler, interaction, name) do
    run(
      interaction,
      "/#{name} interaction #{interaction.id}",
      fn -> handler.acknowledgement(interaction) end,
      fn resolution -> handler.handle(interaction, resolution) end
    )
  end

  @doc """
  Answers the autocomplete `interaction`, of an option of the command
  `name`, with the choices its `handler` suggests
  (`c:Bot.Discord.Infrastructure.CommandHandler.autocomplete/1`), sent as
  the interaction's one response, its acknowledgement and whole answer.
  Discord sends one on each keystroke, so the acting Person is not
  resolved: resolving would register Persons and write to the server per
  key, and the command's own run resolves the Person anyway. No work
  follows.
  """
  @spec run_autocomplete(module(), Interaction.t(), String.t()) :: InteractionOutcome.t()
  def run_autocomplete(handler, interaction, name) do
    subject = "autocomplete of the /#{name} interaction #{interaction.id}"

    with {:ok, {:answered, response, answer}} <-
           call_handler(subject, :acknowledgement, fn -> handler.autocomplete(interaction) end),
         :ok <- acknowledge(interaction, subject, response) do
      answer
    end
  end

  @doc """
  Returns `handler` when it implements `behaviour`, and raises an
  `ArgumentError` naming it otherwise. The button, form and dropdown routers and the consumer
  call it on each handler of their tables once they are compiled (in
  `@after_verify`), so a table that names a module built on no handler
  behaviour fails the build.
  """
  @spec ensure_handler!(module(), module()) :: module()
  def ensure_handler!(handler, behaviour) do
    behaviours =
      handler
      |> Code.ensure_compiled!()
      |> then(& &1.module_info(:attributes))
      |> Keyword.get_values(:behaviour)
      |> List.flatten()

    if behaviour in behaviours do
      handler
    else
      raise ArgumentError,
            "#{inspect(handler)} does not implement #{inspect(behaviour)}, " <>
              "so it cannot be in its table"
    end
  end

  # The handler's acknowledgement is built before Discord is called, so a
  # crash of the handler's own code is told apart from Discord refusing.
  # Each step logs its own failure and says how the interaction ended. The
  # Person is resolved even when the acknowledgement was the whole answer:
  # the interaction may be the member's first.
  defp run(interaction, subject, acknowledgement, handle) do
    with {:ok, acknowledgement} <- call_handler(subject, :acknowledgement, acknowledgement),
         :ok <- acknowledge(interaction, subject, response(acknowledgement)) do
      resolution = ActingPerson.resolve(interaction)
      work(acknowledgement, subject, fn -> handle.(resolution) end)
    end
  end

  defp response({:answer_later, response}), do: response
  defp response({:answered, response, _outcome}), do: response

  defp work({:answered, _response, outcome}, _subject, _handle), do: outcome

  defp work({:answer_later, _response}, subject, handle) do
    case call_handler(subject, :work, handle) do
      {:ok, outcome} -> outcome
      {:crashed, :work} = crashed -> crashed
    end
  end

  # Discord may refuse the acknowledgement, and the call may also exit, as
  # one to Nostrum's rate limiter timing out does.
  defp acknowledge(interaction, subject, response) do
    case send_acknowledgement(interaction, response) do
      :ok ->
        :ok

      {:not_acknowledged, why} ->
        Logger.error("Could not acknowledge the #{subject}: #{why}")
        {:not_acknowledged, :discord_call_failed}
    end
  end

  defp send_acknowledgement(interaction, response) do
    case discord_api().create_interaction_response(interaction, response) do
      {:ok} -> :ok
      # Nostrum returns the body of a 200, which Discord sends instead of its
      # usual 204 when asked for the created response.
      {:ok, _body} -> :ok
      {:error, reason} -> {:not_acknowledged, inspect(reason)}
    end
  catch
    kind, reason ->
      {:not_acknowledged, Crash.format_without_arguments(kind, reason, __STACKTRACE__)}
  end

  # Calls the handler's acknowledgement, or its work once the Person is
  # resolved, and returns what it gave. A crash of its work may come after it edited its response,
  # and an interaction's response is not known to be unedited, so nothing
  # more is answered; a crash of its acknowledgement leaves nothing to
  # send. Either is logged, without the arguments its stack frames carry
  # (see `Crash`), and the consumer's task goes on.
  defp call_handler(subject, step, callback) do
    {:ok, callback.()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The handler of the #{subject} crashed: #{crash}")
      {:crashed, step}
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
