defmodule Bot.Discord.Infrastructure.CommandHandler do
  @moduledoc """
  Answers one slash command. A handler implements only these callbacks:
  `Bot.Discord.Infrastructure.Consumer` names it in its command table,
  which the build checks, registers its `c:definition/0` with Discord with
  the others, and runs every interaction of that command through
  `Bot.Discord.Infrastructure.InteractionHandling`, which sends the
  handler's `c:acknowledgement/1` within Discord's 3 seconds, then
  resolves the acting Person, then calls `c:handle/2` with that
  resolution. A handler neither answers Discord first nor resolves the
  Person itself: the interaction handling's module doc lists the build
  check and the tests that catch one that does.

  `c:handle/2` gets the resolution of the acting Person
  (`t:Bot.Discord.Infrastructure.ActingPerson.resolution/0`): the member
  and their Person, the member alone when the server could not resolve
  the Person, or `:error` after a crash.

  A command with subcommands, such as `/event`, is one handler: its
  definition declares them (options of type 1), the consumer hands it
  only those it declares, and its callbacks answer each, as the
  interaction's one option names it
  (`Bot.Discord.Infrastructure.CommandInvocation`).

  A command with an option marked `autocomplete: true`, as `/event
  view`'s name is, implements `c:autocomplete/1`: Discord sends an
  autocomplete on each keystroke, which the interaction handling answers
  with the choices it gives, its one response, resolving no Person.

  A command that answers later acknowledges with
  `deferred_private_response/0`, wrapped as `{:answer_later, response}`,
  and edits that response in `c:handle/2`, which returns how the command
  ended (see `Bot.Discord.Infrastructure.InteractionOutcome`). A command
  whose acknowledgement is its whole answer returns `{:answered, response,
  answer}` and has no `c:handle/2`.
  Discord shows the bot thinking until it does, so `c:handle/2` edits it
  after a crash of its own work too, guarding its own risky steps. An edit
  Discord refuses, or whose call crashes, is logged, and the member keeps
  seeing the bot thinking until Discord gives up on the interaction:
  nothing can answer once the edit itself fails.
  """

  alias Bot.Discord.Infrastructure.ActingPerson
  alias Bot.Discord.Infrastructure.InteractionHandling
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  @doc "The command as it is registered with Discord, its name included."
  @callback definition() :: map()

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t()) :: InteractionHandling.acknowledgement()

  @doc "The command's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ActingPerson.resolution()) :: InteractionOutcome.work()

  @doc """
  The answer to an autocomplete of one of the command's options, which
  Discord sends on each keystroke: the response that suggests choices,
  sent as the interaction's one response, its whole answer, and how it
  ended. No Person is resolved for it, and no work follows.
  """
  @callback autocomplete(Interaction.t()) ::
              {:answered, map(), InteractionOutcome.answer()}

  @optional_callbacks handle: 2, autocomplete: 1

  @doc """
  Returns `handlers` when no two of them define a command of the same
  name, and raises an `ArgumentError` naming two that do otherwise. The
  consumer calls it on its command table once it is compiled (in
  `@after_verify`): Discord would refuse the bulk overwrite that registers
  two commands of one name, and the consumer looks a handler up by its
  command's name.
  """
  @spec ensure_distinct_names!([module()]) :: [module()]
  def ensure_distinct_names!(handlers) do
    handlers
    |> Enum.group_by(& &1.definition().name)
    |> Enum.find(fn {_name, named} -> length(named) > 1 end)
    |> case do
      nil ->
        handlers

      {name, [first, second | _more]} ->
        raise ArgumentError,
              "#{inspect(first)} and #{inspect(second)} both define the command /#{name}, " <>
                "so they cannot both be in the command table"
    end
  end

  @doc """
  The acknowledgement of a command answered later, privately: "Thinking...",
  seen only by the member who ran the command (interaction response type
  5, message flag EPHEMERAL), until the handler edits it into the answer.
  """
  @spec deferred_private_response() :: %{type: 5, data: %{flags: 64}}
  def deferred_private_response, do: %{type: 5, data: %{flags: 64}}
end
