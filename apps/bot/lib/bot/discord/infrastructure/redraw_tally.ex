defmodule Bot.Discord.Infrastructure.RedrawTally do
  @moduledoc """
  What a redraw of a status card spent and learnt, noted in the process
  that runs it: the Discord requests it made through the tallied ports
  (`Bot.Discord.Infrastructure.TalliedForums` and
  `Bot.Discord.Infrastructure.TalliedForumPosts`), which count each call
  as it returns, and the Discord server of the event it last read through
  `Bot.Discord.Infrastructure.TalliedServer`.
  `Bot.Discord.Infrastructure.EventPosts.update_status_card/1` runs the
  update within `measure/1`, and the status card edits charge the
  requests to their budget and keep the Discord server to share it
  fairly.

  The tally lives in the process dictionary, so a call made in another
  process is not noted, and nothing outside `measure/1` is.
  """

  alias Bot.Discord.Domain.Event

  @key {__MODULE__, :tally}

  @typedoc """
  What a redraw spent and learnt: the Discord requests it made, and the
  Discord server of the event it read, nil when it read none.
  """
  @type t :: %{requests: non_neg_integer(), discord_server_id: String.t() | nil}

  @doc """
  Runs `fun` with a tally of its own, and gives its result with what it
  spent and learnt.
  """
  @spec measure((-> result)) :: {result, t()} when result: term()
  def measure(fun) do
    Process.put(@key, %{requests: 0, discord_server_id: nil})

    try do
      result = fun.()
      {result, Process.get(@key)}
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
    update(&%{&1 | requests: &1.requests + 1})
    result
  end

  @doc """
  Notes the Discord server of the event in `result`, the server's answer
  to a read of an event, for the measure running in this process, if any,
  and gives back `result`.
  """
  @spec event_read(result) :: result when result: term()
  def event_read({:ok, %Event{discord_server_id: discord_server_id}} = result)
      when is_binary(discord_server_id) do
    update(&%{&1 | discord_server_id: discord_server_id})
    result
  end

  def event_read(result), do: result

  defp update(change) do
    case Process.get(@key) do
      nil -> :ok
      tally -> Process.put(@key, change.(tally))
    end
  end
end
