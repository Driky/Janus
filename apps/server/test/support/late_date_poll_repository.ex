defmodule Server.EventPlanning.LateDatePollRepository do
  @moduledoc """
  The real Postgres repository of date polls, except where the other
  request of a race commits just after this one read: a process's first
  opening first runs the competing write the test gave
  `compete_before_open/1`, as if the other request committed between the
  use case's read of the event and its poll and its opening, and a
  process's first vote first runs the one it gave `compete_before_cast/1`,
  its first close the one it gave `compete_before_close/1`, and its first
  bump the one it gave `compete_before_bump/1`, the same way. Later
  openings, votes, closes and bumps, and a process that gave none, write at
  once. `put_clock_behind/0` makes the process's poll IDs earlier than those
  of any poll stored, as a server whose clock is behind.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.EventPlanning.Domain.DatePollRepository

  alias Server.EventPlanning.Domain.DatePollId
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository

  @doc "Makes this process's next poll IDs those of a clock years behind."
  @spec put_clock_behind() :: :ok
  def put_clock_behind do
    Process.put(:clock_behind, true)
    :ok
  end

  # A UUIDv7 starts with its instant, in milliseconds: these, with the
  # first 32 of its 48 bits, are of January 2020.
  @impl true
  def next_id do
    %DatePollId{value: <<_instant::binary-size(8), rest::binary>>} =
      id = EctoDatePollRepository.next_id()

    if Process.get(:clock_behind), do: DatePollId.new!("016f6000" <> rest), else: id
  end

  @impl true
  def next_option_id, do: EctoDatePollRepository.next_option_id()

  @doc "Commits `write` before this process's next opening of a poll, once."
  @spec compete_before_open((-> term())) :: :ok
  def compete_before_open(write) do
    Process.put(:competing_open_write, write)
    :ok
  end

  @impl true
  def open(event, poll, events) do
    case Process.delete(:competing_open_write) do
      nil -> :ok
      write -> write.()
    end

    EctoDatePollRepository.open(event, poll, events)
  end

  @doc "Commits `write` before this process's next vote, once."
  @spec compete_before_cast((-> term())) :: :ok
  def compete_before_cast(write) do
    Process.put(:competing_cast_write, write)
    :ok
  end

  @impl true
  def cast(poll, ballot, previous, events) do
    case Process.delete(:competing_cast_write) do
      nil -> :ok
      write -> write.()
    end

    EctoDatePollRepository.cast(poll, ballot, previous, events)
  end

  @doc "Commits `write` before this process's next close of a poll, once."
  @spec compete_before_close((-> term())) :: :ok
  def compete_before_close(write) do
    Process.put(:competing_close_write, write)
    :ok
  end

  @impl true
  def close(poll, events) do
    compete_with_close()
    EctoDatePollRepository.close(poll, events)
  end

  @impl true
  def close_counting(poll, counted, events) do
    compete_with_close()
    EctoDatePollRepository.close_counting(poll, counted, events)
  end

  defp compete_with_close do
    case Process.delete(:competing_close_write) do
      nil -> :ok
      write -> write.()
    end
  end

  @impl true
  def due_to_close(now, cursor, limit),
    do: EctoDatePollRepository.due_to_close(now, cursor, limit)

  @impl true
  def current(event_id), do: EctoDatePollRepository.current(event_id)

  @impl true
  def open_on(event_id), do: EctoDatePollRepository.open_on(event_id)

  @impl true
  def due_to_bump(now, cursor, limit), do: EctoDatePollRepository.due_to_bump(now, cursor, limit)

  @doc "Commits `write` before this process's next bump of a poll, once."
  @spec compete_before_bump((-> term())) :: :ok
  def compete_before_bump(write) do
    Process.put(:competing_bump_write, write)
    :ok
  end

  @impl true
  def bump(poll, events) do
    case Process.delete(:competing_bump_write) do
      nil -> :ok
      write -> write.()
    end

    EctoDatePollRepository.bump(poll, events)
  end
end
