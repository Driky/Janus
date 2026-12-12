defmodule Server.EventPlanning.Infrastructure.EventRecord do
  @moduledoc """
  An event as stored in `event_planning.events`. Not the domain's Event:
  `Server.EventPlanning.Infrastructure.EctoEventRepository` maps between
  them. `version` is the Event version, which the domain's Event does not
  hold (see `Server.EventPlanning.Infrastructure.EventVersions`), and
  `schedule_event_version` the Event version of the domain event that set
  the moment it is scheduled for, which it does, as it does
  `date_changed_since_publishing`, whether a change after publishing set
  that moment.
  """

  use Ecto.Schema

  alias Server.EventPlanning.Domain.EventStatus

  @schema_prefix "event_planning"
  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "events" do
    field :discord_server_id, :string
    field :status, Ecto.Enum, values: EventStatus.all()
    field :title, :string
    field :description, :string
    field :mode, Ecto.Enum, values: [:fixed_date, :call_for_interest]
    field :starts_at, :utc_datetime
    field :time_zone, :string
    field :duration_minutes, :integer
    field :place, :string
    field :date_set, :boolean, default: false
    field :organizer_ids, {:array, :binary_id}
    field :forum_channel_id, :string
    field :forum_post_id, :string
    field :version, :integer, default: 0
    field :schedule_event_version, :integer
    field :date_changed_since_publishing, :boolean, default: false
    field :took_place_at, :utc_datetime_usec

    timestamps()
  end
end
