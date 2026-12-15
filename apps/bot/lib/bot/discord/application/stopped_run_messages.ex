defmodule Bot.Discord.Application.StoppedRunMessages do
  @moduledoc """
  Looks in a channel for the messages a stopped run of a one-time effect
  may have posted there, so the run that resumes the effect posts only what
  is missing: the confirm request's and a date poll's bump in the event post
  (`Bot.Discord.Application.MentionInPost`), and the poll-closed notice in
  an organizer's direct message channel
  (`Bot.Discord.Application.NotifyPollClosed`).

  The server answers a resumed claim with when a run first claimed the
  effect, at the database's time, the earliest any of it can have been
  posted, however long its Event was frozen before. So the lookup reads
  the channel from a minute before then, a page of 100 messages at a time,
  on past a full page, and at most 5 pages, the 500 messages posted first
  after it. A first run posts seconds after its claim, so in the first
  page, unless 500 messages were posted between that claim and the
  resume, in practice never. Past the bound the lookup is cut, with the
  messages it read, and the caller cannot tell whether what it did not
  find was posted.
  """

  import Bitwise

  alias Bot.Discord.Domain.PostMessage

  # The most messages Discord gives in a page.
  @page 100

  # The most pages a lookup reads.
  @max_pages 5

  # Discord's epoch, the first instant of 2015 in Unix milliseconds, and
  # how much earlier than its first claim a message may seem posted:
  # Discord stamps a message's snowflake by its own clock, the server its
  # claim by the database's. Both are kept by NTP to well under a second;
  # the minute also covers a host whose clock drifted, and costs a
  # minute of the channel's chat at most, a fraction of a page.
  @discord_epoch 1_420_070_400_000
  @clock_margin_ms 60_000

  @typedoc """
  Reads a page of the channel: the at most 100 messages posted right after
  the message whose ID it is given, in no particular order.
  """
  @type read_page ::
          (after_id :: String.t() -> {:ok, [PostMessage.t()]} | {:error, reason :: term()})

  @doc """
  The most messages a lookup reads before it is cut, for a caller to say
  what it did not look past.
  """
  @spec most_read() :: 500
  def most_read, do: @page * @max_pages

  @doc """
  The messages of a channel, read with `read_page`, posted since a run
  first claimed the effect, at `first_claimed_at`: `{:ok, messages}`, all
  of them, `{:cut, messages}`, those of the 5 pages it read, or the first
  refusal `read_page` met.
  """
  @spec since(DateTime.t(), read_page()) ::
          {:ok, [PostMessage.t()]} | {:cut, [PostMessage.t()]} | {:error, reason :: term()}
  def since(%DateTime{} = first_claimed_at, read_page),
    do: read_on(read_page, lookup_after(first_claimed_at), @max_pages, [])

  # The message ID a lookup starts after: a snowflake, as a decimal
  # string, whose time is a minute before the first claim. A snowflake
  # counts its creation time from Discord's epoch, so a message posted
  # after the claim has a greater ID.
  defp lookup_after(first_claimed_at) do
    milliseconds = DateTime.to_unix(first_claimed_at, :millisecond) - @clock_margin_ms
    Integer.to_string((milliseconds - @discord_epoch) <<< 22)
  end

  # A full page may have more after it, read from its greatest ID on.
  defp read_on(_read_page, _after_id, 0 = _pages_left, read), do: {:cut, read}

  defp read_on(read_page, after_id, pages_left, read) do
    case read_page.(after_id) do
      {:ok, page} when length(page) == @page ->
        read_on(read_page, greatest_id(page), pages_left - 1, page ++ read)

      {:ok, page} ->
        {:ok, page ++ read}

      {:error, _reason} = refused ->
        refused
    end
  end

  # Snowflakes grow with time, compared as numbers, since one with more
  # digits is greater.
  defp greatest_id(page),
    do: page |> Enum.map(&String.to_integer(&1.id)) |> Enum.max() |> Integer.to_string()
end
