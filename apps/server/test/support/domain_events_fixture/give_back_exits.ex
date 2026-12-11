defmodule Server.DomainEventsFixture.GiveBackExits do
  @moduledoc """
  The parked stream messages as `Server.DomainEvents.ParkedStreamMessages`
  keeps them, except that giving back replays exits as DBConnection's
  checkout does when the pool it checks out from is gone.
  """

  # Test support, outside the boundaries, like the other fixtures.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.DomainEvents.{ClaimedReplay, ParkedStreamMessages}

  defdelegate claim_replays(consumer, claimed_at), to: ParkedStreamMessages
  defdelegate report_replay(consumer, position, replay, outcome), to: ParkedStreamMessages

  @spec give_back_replays(String.t(), [ClaimedReplay.t()], DateTime.t()) :: no_return()
  def give_back_replays(_consumer, _unsent, _claimed_at),
    do: exit({:noproc, {DBConnection.Holder, :checkout, [:pool_gone, []]}})
end
