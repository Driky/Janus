defmodule Server.Repo.Migrations.AddForumPostReferenceToEventPlanningEvents do
  use Ecto.Migration

  # An event's forum post reference: the forum channel it is posted in,
  # fixed when it is published, and its forum post, recorded once the bot
  # created it. Both are Discord snowflakes as decimal strings, null on a
  # draft.
  def change do
    alter table(:events, prefix: "event_planning") do
      add :forum_channel_id, :text
      add :forum_post_id, :text
    end
  end
end
