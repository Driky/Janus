defmodule Bot.Discord.Infrastructure.DraftEventSubmission do
  @moduledoc """
  The handler of a submitted New event form (action `draft_event`, see
  `Bot.Discord.Domain.DraftEventForm`).
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  alias Bot.Discord.Infrastructure.CommandHandler

  # Drafting asks the server, which may take its timeout and a retry.
  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _modal_id), do: CommandHandler.deferred_private_response()

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(_interaction, _modal_id, _resolution), do: :ok
end
