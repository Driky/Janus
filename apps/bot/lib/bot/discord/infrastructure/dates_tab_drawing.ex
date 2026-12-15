defmodule Bot.Discord.Infrastructure.DatesTabDrawing do
  @moduledoc """
  Draws the Dates tab of the personal event view, read again for a
  Person: the event and its current date poll
  (`Bot.Discord.Application.ReadDatesTab`), drawn by
  `Bot.Discord.Domain.DatesTab` into the edit
  `Bot.Discord.Infrastructure.DatesTabMessage` renders. The Dates tab's
  buttons (`Bot.Discord.Infrastructure.DatesTabButton`) draw it through
  it, and so do the status card's Vote
  (`Bot.Discord.Infrastructure.OpenDatesTabButton`) and a vote
  (`Bot.Discord.Infrastructure.VoteOnDatesSelect`) once it is taken.
  """

  alias Bot.Discord.Application.ReadDatesTab
  alias Bot.Discord.Domain.DatesTab
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.DatesTabMessage

  require Logger

  @doc """
  The edit that draws the Dates tab of the event `event_id` for `person`,
  read again, or why it cannot be drawn. A crash reading the poll or
  drawing the tab is logged without its arguments, naming `interaction`.
  """
  @spec edit(Nostrum.Struct.Interaction.t(), String.t(), map()) ::
          {:ok, map()} | {:error, :not_found | :unavailable | :rejected | :crashed}
  def edit(interaction, event_id, person) do
    with {:ok, {event, poll}} <- ReadDatesTab.run(server(), event_id, person),
         do: {:ok, event |> DatesTab.card(poll) |> DatesTabMessage.edit()}
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error("Drawing the dates tab of the interaction #{interaction.id} crashed: #{crash}")

      {:error, :crashed}
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
