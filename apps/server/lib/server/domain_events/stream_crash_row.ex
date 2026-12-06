defmodule Server.DomainEvents.StreamCrashRow do
  @moduledoc """
  A row of `domain_events.stream_crashes`: the crash record of one
  consumer, how many times in a row its stream process crashed at one
  position, with the last crash's error. Read and written through
  `Server.DomainEvents.StreamCrashes` only.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  @primary_key {:consumer, :string, autogenerate: false}
  schema "stream_crashes" do
    field :transaction_id, :integer
    field :sequence, :integer
    field :crashes, :integer
    field :error, :string
    field :first_crashed_at, :utc_datetime_usec
    field :last_crashed_at, :utc_datetime_usec
  end
end
