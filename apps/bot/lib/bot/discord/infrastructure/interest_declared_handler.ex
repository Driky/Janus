defmodule Bot.Discord.Infrastructure.InterestDeclaredHandler do
  @moduledoc """
  The handler of `InterestDeclared`: a Person declared interest in an
  event, so the bot makes them follow the event's forum post, so the
  mentions and messages posted in it reach them
  (`Bot.Discord.Application.FollowEventPost`, run by
  `Bot.Discord.Infrastructure.EventPosts`): it edits the status card's
  text to mention them, resolving that mention alone, then edits the
  mention away (see `Bot.Discord.Domain.Following`). The server records
  `InterestDeclared` when the click put the Person on the roster, a
  Declined one coming back included, and when it took a Going participant
  back to Interested, who is followed again, as a replay would; a repeat
  click of one already Interested records nothing, so follows nothing
  again. Every other domain event is left
  alone; the `RosterChanged` recorded after it has the card redrawn by its
  own handler.

  **Critical.** Following is a one-time effect that nothing repeats: no
  later redraw of the status card makes anyone follow the post, since
  every other edit of it resolves no mention. And later handlers depend
  on it: the post's milestones, digests and poll bumps are posted in the
  post to reach the people who follow it, and the "Someone leaves the
  event post" policy presumes they followed. So a failure freezes the
  Event (see `Bot.Discord.Infrastructure.DomainEventHandler`), holding
  back its later domain events until the server's retry follows. Because
  of that, the handler fails only when following could still work on a
  retry (a read the follow needs, the mention or the reopen refused, the
  post closed again after its reopen, a drawing of a post not yet
  recorded that failed, a server that does not know the read of a
  Person's Discord account yet, too little time left), and when this run
  reopened the post of an event cancelled since and could not close it
  again. Everything else succeeds: nothing to follow (an event a reader
  acting for no Person does not see, a cancelled event, whose post is
  closed and locked, an event that took place, is settling up or done,
  no Person under the PersonId, a Person with no Discord account, or one
  no longer on the roster) is logged at info, naming the Person by
  PersonId alone; a cancelled event's post that an earlier run left open
  and this run could not read or close is logged as a warning naming the
  event and the post, since closing a cancelled event's post is the
  `EventCancelled` handler's job, which logs and moves on; a post or
  status card a moderator deleted, which nobody can follow, now or on a
  retry, is logged as a warning naming the event and the post; a
  mention Discord refused to edit away is logged as a warning naming the
  event and the post, since the Person follows already and the redraw of
  the card on the `RosterChanged` that follows clears the text. Each
  drawing of the post the follow runs is logged as any drawing is
  (duplicates left, a sweep stopped, a post gone), through
  `Bot.Discord.Infrastructure.EventPosts`.

  Every step is idempotent: a second delivery, a replay or a retry while
  the Person is still on the roster and the event still takes interest
  makes them follow again, which changes nothing for one who still
  follows, and brings back one who left the post themselves, as any
  mention of them would; one later than that follows nothing.
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Bot.Discord.Infrastructure.FollowLog
  alias Janus.Client.InterestDeclared

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%InterestDeclared{data: %{event_id: event_id, person_id: person_id}}) do
    event_id
    |> EventPosts.follow(person_id)
    |> FollowLog.logged(event_id, person_id, "declared interest in")
  end

  def handle_event(_domain_event), do: :ok
end
