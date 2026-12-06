defmodule Server.Repo.Migrations.AddForumPostReferenceToEventPlanningEvents do
  use Ecto.Migration

  # An event's forum post reference: the forum channel it is posted in,
  # fixed when it is published, and its forum post, recorded once the bot
  # created it (first writer wins). Both are Discord snowflakes as decimal
  # strings. The checks hold the domain's rules: a forum channel exactly
  # when the event is past the draft, and a post only with a forum channel.
  def up do
    alter table(:events, prefix: "event_planning") do
      add :forum_channel_id, :text
      add :forum_post_id, :text
    end

    create constraint(:events, :forum_channel_id_is_a_snowflake,
             prefix: "event_planning",
             check: """
             forum_channel_id IS NULL OR CASE WHEN forum_channel_id ~ '^[1-9][0-9]{0,19}$'
               THEN forum_channel_id::numeric <= 18446744073709551615
               ELSE false
             END
             """
           )

    create constraint(:events, :forum_post_id_is_a_snowflake,
             prefix: "event_planning",
             check: """
             forum_post_id IS NULL OR CASE WHEN forum_post_id ~ '^[1-9][0-9]{0,19}$'
               THEN forum_post_id::numeric <= 18446744073709551615
               ELSE false
             END
             """
           )

    create constraint(:events, :has_a_forum_channel_exactly_once_published,
             prefix: "event_planning",
             check: "(forum_channel_id IS NULL) = (status = 'draft')"
           )

    create constraint(:events, :has_a_forum_post_only_in_a_forum_channel,
             prefix: "event_planning",
             check: "forum_post_id IS NULL OR forum_channel_id IS NOT NULL"
           )
  end

  def down do
    alter table(:events, prefix: "event_planning") do
      remove :forum_post_id
      remove :forum_channel_id
    end
  end
end
