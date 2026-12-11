defmodule Server.Repo.Migrations.AddDraftedAgainFromToEventPlanningDraftRequests do
  use Ecto.Migration

  # The draft a request drafted again from, by its EventId, null for a
  # request that drafted a new event, as every request stored so far did.
  # It is part of what the request asked, which a retry under the same key
  # is compared with. No foreign key: a request keeps what it asked, as
  # asked, as its other columns do.
  def change do
    alter table(:draft_requests, prefix: "event_planning") do
      add :drafted_again_from, :uuid, null: true
    end
  end
end
