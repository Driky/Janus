defmodule Server.EventPlanning.Infrastructure.ParticipationRecord do
  @moduledoc """
  A participation as stored in `event_planning.participations`. Not the
  domain's Participation:
  `Server.EventPlanning.Infrastructure.EctoParticipationRepository` maps
  between them.
  """

  use Ecto.Schema

  @schema_prefix "event_planning"
  @primary_key false
  @timestamps_opts [type: :utc_datetime_usec]

  schema "participations" do
    field :event_id, :binary_id, primary_key: true
    field :person_id, :binary_id, primary_key: true
    field :status, Ecto.Enum, values: [:interested, :going, :declined, :withdrawn]
    field :joined_at, :utc_datetime_usec

    timestamps()
  end
end
