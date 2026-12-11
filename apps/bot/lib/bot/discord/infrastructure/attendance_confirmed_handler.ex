defmodule Bot.Discord.Infrastructure.AttendanceConfirmedHandler do
  @moduledoc """
  The handler of `AttendanceConfirmed`: a participant confirmed Going,
  from the status card or from a confirm request, so the bot makes them
  follow the event's forum post, as the `InterestDeclared` handler does
  for Interested (`Bot.Discord.Application.FollowEventPost`, run by
  `Bot.Discord.Infrastructure.EventPosts`), with the same rules: a Going
  participant is on the roster, and the follow re-checks the event and
  the Person's participation as they are when it runs.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Bot.Discord.Infrastructure.FollowLog
  alias Janus.Client.AttendanceConfirmed

  @impl true
  def handle_event(%AttendanceConfirmed{data: %{event_id: event_id, person_id: person_id}}) do
    event_id
    |> EventPosts.follow(person_id)
    |> FollowLog.logged(event_id, person_id, "confirmed Going at")
  end

  def handle_event(_domain_event), do: :ok
end
