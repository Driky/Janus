defmodule Bot.Discord.Infrastructure.EventCommand do
  @moduledoc """
  The handler of `/event`, whose subcommands open what an organizer needs
  for an event, privately. So far it has one, `/event new`, which answers
  with the choice of the new event's mode
  (`Bot.Discord.Infrastructure.NewEventForm.mode_choice/1`), the same
  answer as the Start here post's New event button, so an organizer can
  draft an event from any channel of the Discord server. Each button of
  the choice opens the form of its mode
  (`Bot.Discord.Infrastructure.ModeButton`), whose submission is drafted
  (`Bot.Discord.Infrastructure.DraftEventSubmission`) and answered with
  the event's setup card.

  The acknowledgement is the choice, privately, and the command ends
  `:done`. In a Discord server the server says has no forum channel yet,
  where it drafts nothing, the acknowledgement is instead a private
  message saying a Discord server admin must run `/setup` first, and the
  command ends refused (`:no_forum_channel`). The interaction handling
  still resolves the acting Person after it, leaving this handler nothing
  to do: the acknowledgement is the whole answer.
  """

  @behaviour Bot.Discord.Infrastructure.CommandHandler

  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.NewEventForm

  # Anyone may draft an event, so every member sees it, but only in a
  # Discord server (context 0): an event belongs to the Discord server
  # whose forum it will be posted in, and the server drafts none without
  # one. Each subcommand is an option of type 1.
  @definition %{
    name: "event",
    description: "Draft an event",
    type: 1,
    contexts: [0],
    options: [
      %{
        type: 1,
        name: "new",
        description: "Draft a new event, with a fixed date or as a call for interest"
      }
    ]
  }

  @impl CommandHandler
  def definition, do: @definition

  @impl CommandHandler
  def acknowledgement(%{data: %{options: [%{name: "new"}]}} = interaction),
    do: NewEventForm.mode_choice(interaction)
end
