defmodule Bot.Discord.Application.Retry do
  @moduledoc """
  The one retry the use cases that write an event's post give a run a
  failure that may pass stopped (`Bot.Discord.Application.DrawEventPost`,
  `Bot.Discord.Application.UpdateStatusCard`,
  `Bot.Discord.Application.FollowEventPost` and
  `Bot.Discord.Application.NotifyWithdrawal`, the last two of which also
  read `time_left/1` to start each attempt only with an attempt's time
  left):
  the server away, timing out, failing or limiting the bot's rate,
  Discord failing for a moment, or the bot still connecting to Discord.
  Every step of those runs is idempotent, so the run is tried again once,
  whole, after `retry_delay`.

  A run has a deadline, the timeout at which its caller kills it: the
  retry starts only with `retry_delay` and `attempt_time` left before it,
  and otherwise the run ends with `{:no_time_to_retry, failure}`, the
  failure that stopped it. Any other failure ends the run as it is, a
  failure that is no `{step, reason}` pair included, such as the follow's
  `:no_time_to_follow` and `:post_not_recorded`, which are never
  retried.
  """

  @typedoc """
  What the retry reads of a run's ports: how long to wait before it, in
  milliseconds; the deadline by which the run must be over, an instant
  of `System.monotonic_time(:millisecond)`; and the time, in
  milliseconds, an attempt is given.
  """
  @type ports :: %{
          required(:retry_delay) => non_neg_integer(),
          required(:deadline) => integer(),
          required(:attempt_time) => non_neg_integer(),
          optional(:clock) => (-> integer()),
          optional(atom()) => term()
        }

  @doc """
  The result of a run whose first attempt gave `result`: that result, or,
  when a failure that may pass, `{:error, {step, reason}}`, stopped it,
  the result of `retry` called after `retry_delay`, or the failure with
  no time to retry.
  """
  @spec once(ports(), result, (-> result)) :: result | {:error, {:no_time_to_retry, term()}}
        when result: term()
  def once(ports, {:error, {_step, reason} = failure} = failed, retry) do
    cond do
      not passing?(reason) ->
        failed

      time_left(ports) < ports.retry_delay + ports.attempt_time ->
        {:error, {:no_time_to_retry, failure}}

      true ->
        Process.sleep(ports.retry_delay)
        retry.()
    end
  end

  def once(_ports, result, _retry), do: result

  @doc """
  The time left before the run's deadline, in milliseconds, by the run's
  `clock`, a function giving the current instant on the deadline's
  scale, or by `System.monotonic_time(:millisecond)` for a run with none.
  """
  @spec time_left(ports()) :: integer()
  def time_left(%{deadline: deadline} = ports) when is_integer(deadline),
    do: deadline - now(ports)

  defp now(%{clock: clock}) when is_function(clock, 0), do: instant(clock.())
  defp now(_ports), do: System.monotonic_time(:millisecond)

  # A clock gives an instant in whole milliseconds, as the monotonic one.
  defp instant(instant) when is_integer(instant), do: instant

  # A failure a moment later may not meet: the server away, timing out,
  # failing or limiting the bot's rate, Discord failing for a moment, or
  # the bot still connecting to Discord.
  defp passing?(:unavailable), do: true
  defp passing?({:discord_unavailable, _error}), do: true
  defp passing?(:bot_user_unknown), do: true
  defp passing?(_reason), do: false
end
