defmodule Bot.Discord.Infrastructure.CurrentSchedule do
  @moduledoc """
  The date an event has now, read for the private reply to a Going or a
  Can't make it the server refused because the button was drawn for a
  date the event no longer has (`Bot.Discord.Domain.AttendanceReply.date_changed/1`),
  so the member learns the date they now answer for. The event is read as
  the Person who clicked may see it. A read that fails gives nil, the
  server client having logged why, and so does one that crashes, logged
  here without its arguments: the reply then sends the member to where
  the date is shown, the latest request and the status card.
  """

  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.Crash

  require Logger

  @doc """
  The schedule of the event `event_id` as the Person `person_id` may see
  it, or nil when it cannot be read, for the reply to the button
  interaction `interaction_id`, after `clicked` (`"a Going"`, `"a Can't
  make it"`), which the log line names.
  """
  @spec read(String.t(), String.t(), String.t(), String.t()) :: EventSchedule.t() | nil
  def read(interaction_id, event_id, person_id, clicked) do
    case server().get_event(event_id, person_id) do
      {:ok, event} -> event.schedule
      {:error, _reason} -> nil
    end
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Reading the event's date after #{clicked} drawn for another date, from the button " <>
          "interaction #{interaction_id}, crashed: #{crash}"
      )

      nil
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end
