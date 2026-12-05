defmodule Bot.Discord.Infrastructure.CommandHandler do
  @moduledoc """
  Answers one slash command. A handler implements only these callbacks:
  `Bot.Discord.Infrastructure.Consumer` names it in its command table,
  which it checks while it compiles, registers its `c:definition/0` with
  Discord with the others, and runs every interaction of that command
  through `Bot.Discord.Infrastructure.InteractionHandling`, which sends the
  handler's `c:acknowledgement/1` within Discord's 3 seconds, then
  resolves the acting Person, then calls `c:handle/2` with that
  resolution. A handler therefore never answers Discord first itself, nor
  resolves the Person, and a command cannot be registered without one.

  A command that answers later acknowledges with
  `deferred_private_response/0` and edits that response in `c:handle/2`.
  Discord shows the bot thinking until it does, so `c:handle/2` always
  edits it, after a crash of its own work too.
  """

  alias Bot.Discord.Infrastructure.ActingPerson
  alias Nostrum.Struct.Interaction

  @doc "The command as it is registered with Discord, its name included."
  @callback definition() :: map()

  @doc "The interaction response to send first, within Discord's 3 seconds."
  @callback acknowledgement(Interaction.t()) :: map()

  @doc "The command's work, once it is acknowledged and the acting Person resolved."
  @callback handle(Interaction.t(), ActingPerson.resolution()) :: :ok

  @doc """
  The acknowledgement of a command answered later, privately: "Thinking...",
  seen only by the member who ran the command (interaction response type
  5, message flag EPHEMERAL), until the handler edits it into the answer.
  """
  @spec deferred_private_response() :: %{type: 5, data: %{flags: 64}}
  def deferred_private_response, do: %{type: 5, data: %{flags: 64}}
end
