defmodule Server.EventPlanning.Application.MarkEventsTookPlace do
  @moduledoc """
  Marks the scheduled events whose end has passed as took place.
  """

  alias Server.EventPlanning.Domain.Event

  @typedoc "What a run did: how many events it marked."
  @type outcome :: %{marked: non_neg_integer()}

  @doc """
  Runs the use case with `events`, an implementation of
  `Server.EventPlanning.Domain.EventRepository`, at `now`, the current
  instant, reading at most `batch_size` events at a time.
  """
  @spec run(module(), DateTime.t(), pos_integer()) :: outcome()
  def run(events, %DateTime{} = now, batch_size) do
    marked =
      now
      |> events.ended_scheduled(batch_size)
      |> Enum.count(fn event ->
        {:ok, took_place, recorded} = Event.mark_took_place(event, now)
        :ok == events.mark_took_place(took_place, recorded)
      end)

    %{marked: marked}
  end
end
