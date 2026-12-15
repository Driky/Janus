defmodule Server.Repo.Migrations.AddAutoAcceptToEventPlanningDatePolls do
  use Ecto.Migration

  # Whether the poll's clear leader is chosen at its deadline, as its
  # organizer chose when they opened it; never changed afterwards.
  #
  # The default is for the older server, which still serves while this
  # runs, and after a rollback: it opens polls without naming the column,
  # for organizers it never asked, so their date stays theirs to pick. So
  # does that of every poll opened before. It closes a poll with auto-accept
  # on as any other, choosing no date.
  def change do
    alter table(:date_polls, prefix: "event_planning") do
      add :auto_accept, :boolean, null: false, default: false
    end
  end
end
