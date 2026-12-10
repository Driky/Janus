defmodule Bot.Discord.Infrastructure.RedrawTally do
  @moduledoc """
  What a redraw of a status card spent, counted in the process that runs
  it: the Discord requests it made through the tallied ports
  (`Bot.Discord.Infrastructure.TalliedForumPosts`), which count each call
  as it returns. `Bot.Discord.Infrastructure.EventPosts.update_status_card/1`
  runs the update within `measure/1`, and the status card edits charge
  what it reports to their budget.

  The tally lives in the process dictionary, so a call made in another
  process is not counted, and nothing outside `measure/1` is.
  """

  @key {__MODULE__, :requests}

  @typedoc "What a redraw spent: the Discord requests it made."
  @type t :: %{requests: non_neg_integer()}

  @doc """
  Runs `fun` with a tally of its own, and gives its result with what it
  spent.
  """
  @spec measure((-> result)) :: {result, t()} when result: term()
  def measure(fun) do
    Process.put(@key, 0)

    try do
      result = fun.()
      {result, %{requests: Process.get(@key)}}
    after
      Process.delete(@key)
    end
  end

  @doc """
  Counts one Discord request for the measure running in this process, if
  any, and gives back `result`, the request's answer.
  """
  @spec request(result) :: result when result: term()
  def request(result) do
    case Process.get(@key) do
      nil -> :ok
      requests -> Process.put(@key, requests + 1)
    end

    result
  end
end
