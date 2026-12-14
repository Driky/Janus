defmodule Server.EventPlanning.Infrastructure.DateOptionRecord do
  @moduledoc """
  A date option as stored in `event_planning.date_poll_options`. Not the
  domain's DateOption:
  `Server.EventPlanning.Infrastructure.EctoDatePollRepository` maps
  between them.
  """

  use Ecto.Schema

  @schema_prefix "event_planning"
  @primary_key {:id, :binary_id, autogenerate: false}

  schema "date_poll_options" do
    field :date_poll_id, :binary_id
    field :starts_at, :utc_datetime
  end
end
