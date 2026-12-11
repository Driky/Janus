defmodule Server.EventPlanning.Infrastructure.DraftRequestRecord do
  @moduledoc """
  A request that drafted an event, as stored in
  `event_planning.draft_requests` under the acting Person and the
  idempotency key their client gave it. Not the domain's DraftRequest:
  `Server.EventPlanning.Infrastructure.EctoEventRepository` maps between
  them.
  """

  use Ecto.Schema

  @schema_prefix "event_planning"
  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec, updated_at: false]

  schema "draft_requests" do
    field :acting_person_id, :binary_id, primary_key: true
    field :idempotency_key, :string, primary_key: true
    field :event_id, :binary_id
    field :discord_server_id, :string
    field :title, :string
    field :description, :string
    field :mode, :string
    field :starts_at, :utc_datetime
    field :time_zone, :string
    field :duration_minutes, :integer
    field :drafted_again_from, :binary_id

    timestamps()
  end
end
