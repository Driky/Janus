defmodule Server.Repo.Migrations.AllowACancelledDraftInEventPlanningEvents do
  use Ecto.Migration

  # A forum channel exactly when the event is past the draft, as before,
  # except for a cancelled event: one cancelled while a draft never had a
  # forum channel, one cancelled once published keeps the one fixed at
  # publish. Every other status keeps the old rule.
  def up do
    drop constraint(:events, :has_a_forum_channel_exactly_once_published,
           prefix: "event_planning"
         )

    create constraint(:events, :has_a_forum_channel_exactly_once_published,
             prefix: "event_planning",
             check: "status = 'cancelled' OR (forum_channel_id IS NULL) = (status = 'draft')"
           )
  end

  # Fails while a cancelled draft is stored, which the old rule refuses: an
  # older server writes no cancelled event, so it needs no revert (see the
  # README's rollback notes).
  def down do
    drop constraint(:events, :has_a_forum_channel_exactly_once_published,
           prefix: "event_planning"
         )

    create constraint(:events, :has_a_forum_channel_exactly_once_published,
             prefix: "event_planning",
             check: "(forum_channel_id IS NULL) = (status = 'draft')"
           )
  end
end
