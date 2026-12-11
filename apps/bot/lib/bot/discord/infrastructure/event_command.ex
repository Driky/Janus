defmodule Bot.Discord.Infrastructure.EventCommand do
  @moduledoc """
  The handler of `/event`, whose subcommands draft an event or open one,
  privately. `/event new` answers with the choice of the new event's mode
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

  `/event view` opens the personal event view of an event of the Discord
  server it runs in, found by its name. As the member types it, Discord
  sends autocompletes, each answered (`autocomplete/1`) with at most 25
  events whose title contains what they typed so far, as the server finds
  them for their Discord user ID (`find_events_by_name`, which registers
  nobody), each a choice whose value is the event's ID
  (`Bot.Discord.Domain.EventChoice`). No Person is resolved for an
  autocomplete. A read that fails is answered with no choice, ending
  refused with its reason, and one that crashes too, logged without its
  arguments, which hold what the member typed, ending refused as
  `:crashed`. The command itself is acknowledged with a deferred private
  reply, then, with the Person resolved, shows the view of the event
  picked on its Overview tab, as Details does
  (`Bot.Discord.Infrastructure.EventViewReply`). A value that is no event
  ID (the member sent what they typed without picking a suggestion),
  which the server is not asked about, an event the member may not see,
  or one of another Discord server is answered that no event matches the
  name here (`Bot.Discord.Domain.EventChoice.no_such_event/0`), ending
  refused as `:no_such_event`.
  """

  @behaviour Bot.Discord.Infrastructure.CommandHandler

  alias Bot.Discord.Application.ReadPersonalEventView
  alias Bot.Discord.Domain.EventChoice
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.CommandHandler
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.EventViewReply
  alias Bot.Discord.Infrastructure.NewEventForm

  require Logger

  # Anyone may draft an event, so every member sees it, but only in a
  # Discord server (context 0): an event belongs to the Discord server
  # whose forum it will be posted in, and the server drafts none without
  # one. Each subcommand is an option of type 1.
  @definition %{
    name: "event",
    description: "Draft an event, or open your view of one",
    type: 1,
    contexts: [0],
    options: [
      %{
        type: 1,
        name: "new",
        description: "Draft a new event, with a fixed date or as a call for interest"
      },
      %{
        type: 1,
        name: "view",
        description: "Open your private view of an event, found by its name",
        options: [
          %{
            type: 3,
            name: "name",
            description: "The event's name: pick one of the suggestions",
            required: true,
            autocomplete: true,
            max_length: 100
          }
        ]
      }
    ]
  }

  @impl CommandHandler
  def definition, do: @definition

  @impl CommandHandler
  def acknowledgement(%{data: %{options: [%{name: "new"}]}} = interaction),
    do: NewEventForm.mode_choice(interaction)

  def acknowledgement(%{data: %{options: [%{name: "view"}]}}),
    do: {:answer_later, CommandHandler.deferred_private_response()}

  @impl CommandHandler
  def handle(%{data: %{options: [%{name: "view", options: options}]}} = interaction, resolution) do
    [%{name: "name", value: name}] = options
    %{server_id: server_id} = ActingMember.ids(interaction)

    EventViewReply.show(
      interaction,
      "/event view interaction #{interaction.id}",
      resolution,
      &read_here(EventChoice.picked_event_id(name), server_id, &1),
      {EventChoice.no_such_event(), :no_such_event}
    )
  end

  @impl CommandHandler
  def autocomplete(%{data: %{options: [%{name: "view", options: options}]}} = interaction) do
    %{value: typed} = Enum.find(options, & &1.focused)
    %{user_id: user_id, server_id: server_id} = ActingMember.ids(interaction)

    case found(interaction, user_id, server_id, typed) do
      {:ok, entries} -> suggest(Enum.map(entries, &EventChoice.choice/1), :done)
      {:error, reason} -> suggest([], {:refused, reason})
    end
  end

  # The server client logs a read that fails; a crash is logged here,
  # without the arguments its stack frames carry, which hold what the
  # member typed.
  defp found(interaction, user_id, server_id, typed) do
    server().find_events_by_name(user_id, server_id, typed)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Suggesting the events of the autocomplete interaction #{interaction.id} by name " <>
          "crashed: #{crash}"
      )

      {:error, :crashed}
  end

  # The autocomplete's one response: no choice at all, rather than no
  # response, which Discord shows as an error.
  defp suggest(choices, answer), do: {:answered, %{type: 8, data: %{choices: choices}}, answer}

  # The command opens an event of the Discord server it runs in only: one
  # of another, which the member may see as anyone sees a published
  # event, is answered as no event.
  # Text the member typed without picking a suggestion names no event, so
  # the server is not asked.
  defp read_here(:none, _server_id, _person), do: {:error, :not_found}

  defp read_here({:ok, event_id}, server_id, person) do
    case ReadPersonalEventView.run(server(), event_id, person) do
      {:ok, %{event: %{discord_server_id: ^server_id}} = view} -> {:ok, view}
      {:ok, _elsewhere} -> {:error, :not_found}
      {:error, reason} -> {:error, reason}
    end
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
