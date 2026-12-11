defmodule Bot.Discord.Infrastructure.PlaceSetHandler do
  @moduledoc """
  The handler of `PlaceSet`.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.StatusCardEdits
  alias Janus.Client.PlaceSet

  @impl true
  def handle_event(%PlaceSet{data: %{event_id: event_id}}), do: StatusCardEdits.mark(event_id)
end
