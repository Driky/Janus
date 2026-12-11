defmodule Bot.Discord.Infrastructure.EventCommand do
  @moduledoc """
  The handler of `/event`, whose subcommands open what an organizer needs
  for an event, privately. So far it has one, `/event new`, which opens
  the New event form (`Bot.Discord.Infrastructure.NewEventForm`), the
  same form as the Start here post's New event button, so an organizer
  can draft an event from any channel of the Discord server. The form's
  submission is drafted as the button's is
  (`Bot.Discord.Infrastructure.DraftEventSubmission`), and answered with
  the event's setup card.

  Discord opens a form only as an interaction's first answer, within its
  3 seconds, so the acknowledgement is the form, prefilled with the time
  zone the server suggests for the member when it suggests one in time,
  and the command ends `:done`. In a Discord server the server says has
  no forum channel yet, where it drafts nothing, the acknowledgement is
  instead a private message saying a Discord server admin must run
  `/setup` first, and the command ends refused (`:no_forum_channel`). The
  interaction handling still resolves the acting Person after it, leaving
  this handler nothing to do: the acknowledgement is the whole answer.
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
      %{type: 1, name: "new", description: "Open the form to draft a new event"}
    ]
  }

  @impl CommandHandler
  def definition, do: @definition

  @impl CommandHandler
  def acknowledgement(%{data: %{options: [%{name: "new"}]}} = interaction),
    do: NewEventForm.acknowledgement(interaction, :fixed_date)
end
