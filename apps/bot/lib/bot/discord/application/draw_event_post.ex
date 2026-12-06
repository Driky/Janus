defmodule Bot.Discord.Application.DrawEventPost do
  @moduledoc """
  Draws the forum post of an event: makes sure it exists, then redraws it
  from the event as the server says it now. Every handler for an event
  runs it, so the post converges on the event's current state whichever
  ran last.
  """

  @typedoc """
  The ports it runs with: the server, Discord's forums and their posts,
  and how long to wait, in milliseconds, before the one retry of a run a
  passing failure stopped.
  """
  @type ports :: %{
          server: module(),
          forums: module(),
          posts: module(),
          retry_delay: non_neg_integer()
        }

  @typedoc """
  How a run ended: the post drawn, or nothing to draw, since a reader
  acting for no Person does not see the event (a draft, or gone).
  """
  @type outcome :: :drawn | :not_published

  @doc "Draws the post of the event `event_id` with `ports`."
  @spec run(ports(), String.t()) :: {:ok, outcome()} | {:error, term()}
  def run(%{server: server}, event_id) do
    case server.get_event(event_id, nil) do
      {:error, :not_found} -> {:ok, :not_published}
    end
  end
end
