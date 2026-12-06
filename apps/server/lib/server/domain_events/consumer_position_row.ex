defmodule Server.DomainEvents.ConsumerPositionRow do
  @moduledoc """
  A row of `domain_events.consumer_positions`: the checkpoint one consumer
  of the outbox saved, the position of the last row it dealt with, and when
  it saved it. Read and written through
  `Server.DomainEvents.ConsumerPositions` only.
  """

  use Ecto.Schema

  @schema_prefix "domain_events"
  @primary_key {:consumer, :string, autogenerate: false}
  schema "consumer_positions" do
    field :transaction_id, :integer
    field :sequence, :integer
    field :updated_at, :utc_datetime_usec
  end
end
