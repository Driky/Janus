defmodule Server.EventPlanning.Infrastructure.TookPlaceScheduler do
  @moduledoc """
  The scheduler's job that marks the scheduled events whose end has
  passed as took place.
  """

  alias Server.EventPlanning.Application.MarkEventsTookPlace
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  # Emitted once per run; ServerWeb.Telemetry sums it.
  @marked_event [:server, :event_planning, :took_place, :marked]

  @doc """
  Marks the scheduled events whose end has passed as took place, once.

  Options: `:batch_size` and `:now`, the current instant.
  """
  @spec mark(keyword()) :: MarkEventsTookPlace.outcome()
  def mark(options) do
    now = Keyword.fetch!(options, :now)
    batch_size = Keyword.fetch!(options, :batch_size)
    outcome = MarkEventsTookPlace.run(EctoEventRepository, now, batch_size)
    :telemetry.execute(@marked_event, %{count: outcome.marked}, %{})
    outcome
  end
end
