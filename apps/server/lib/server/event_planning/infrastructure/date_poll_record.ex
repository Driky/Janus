defmodule Server.EventPlanning.Infrastructure.DatePollRecord do
  @moduledoc """
  A date poll as stored in `event_planning.date_polls`. Not the domain's
  DatePoll: `Server.EventPlanning.Infrastructure.EctoDatePollRepository`
  maps between them, reading its date options from
  `Server.EventPlanning.Infrastructure.DateOptionRecord`.
  """

  use Ecto.Schema

  @schema_prefix "event_planning"
  @primary_key {:id, :binary_id, autogenerate: false}
  @timestamps_opts [type: :utc_datetime_usec]

  schema "date_polls" do
    field :event_id, :binary_id
    field :status, Ecto.Enum, values: [:open, :closed]

    field :closed_reason, Ecto.Enum, values: [:deadline, :organizer, :pick, :set_date, :cancel]

    field :opened_at, :utc_datetime
    field :deadline_at, :utc_datetime
    field :duration_minutes, :integer
    field :time_zone, :string
    field :bump_every_day, :boolean
    field :auto_accept, :boolean
    field :chosen_option_id, :binary_id
    field :last_bump_at, :utc_datetime

    timestamps()
  end
end
