defmodule Server.DomainEvents.OneTimeEffectsConcurrencyTest do
  # Two claims must each run on a connection of their own, as two bots of
  # an overlapping deploy do, so this test runs outside the SQL sandbox,
  # against real Postgres, and deletes what it stored. Not async: the
  # sandbox mode is global while it runs, and ExUnit runs sync tests after
  # async ones.
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Server.DomainEvents.OneTimeEffects
  alias Server.Repo

  @effect "confirm_request"
  @event_version 7
  @lease_ms 25_000

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
  end

  # The first claim has inserted the record and not committed when the
  # second comes: the second waits for it on the key, then finds it held,
  # so the two never both do the effect.
  test "two claims at once of an effect never claimed: one answers first, the other held" do
    consumer = unique_consumer()
    key = key()
    on_exit(fn -> delete_stored(consumer) end)

    first = claim_and_pause(consumer, key)
    assert_receive {:claimed, first_pid}, 5_000
    second = Task.async(fn -> OneTimeEffects.claim(consumer, key, claimant(), @lease_ms) end)
    :ok = wait_until_a_lock_is_waited_for()
    send(first_pid, :go)

    assert {Task.await(first), Task.await(second)} == {{:ok, :first}, {:ok, :held}}
  end

  # A crashed run's lease is over: two runs that come for it at once do
  # not both resume it, the one that waited finds the lease the other
  # took.
  test "two claims at once of an effect whose lease is over: one answers resumed, the other held" do
    consumer = unique_consumer()
    key = key()
    on_exit(fn -> delete_stored(consumer) end)
    {:ok, :first} = OneTimeEffects.claim(consumer, key, claimant(), @lease_ms)
    end_lease!(consumer, key)

    first = claim_and_pause(consumer, key)
    assert_receive {:claimed, first_pid}, 5_000
    second = Task.async(fn -> OneTimeEffects.claim(consumer, key, claimant(), @lease_ms) end)
    :ok = wait_until_a_lock_is_waited_for()
    send(first_pid, :go)

    assert {{:ok, {:resumed, %DateTime{}}}, {:ok, :held}} =
             {Task.await(first), Task.await(second)}
  end

  # A claim in a transaction of its own that, once it claimed, tells the
  # test and waits, holding the record's lock, until the test lets it
  # commit.
  defp claim_and_pause(consumer, key) do
    test_process = self()

    Task.async(fn ->
      {:ok, claim} =
        Repo.transaction(fn ->
          claim = OneTimeEffects.claim(consumer, key, claimant(), @lease_ms)
          send(test_process, {:claimed, self()})

          receive do
            :go -> claim
          end
        end)

      claim
    end)
  end

  defp wait_until_a_lock_is_waited_for(attempts_left \\ 5_000)

  defp wait_until_a_lock_is_waited_for(0), do: flunk("no claim waited for the other")

  defp wait_until_a_lock_is_waited_for(attempts_left) do
    %{rows: [[waiting]]} = Repo.query!("SELECT count(*) FROM pg_locks WHERE NOT granted")
    if waiting > 0, do: :ok, else: wait_until_a_lock_is_waited_for(attempts_left - 1)
  end

  # The lease of the claim of `key` ended a second ago.
  defp end_lease!(consumer, key) do
    Repo.query!(
      "UPDATE domain_events.one_time_effects SET lease_expires_at = now() - interval '1 second' " <>
        "WHERE consumer = $1 AND effect = $2 AND event_id = $3::uuid AND event_version = $4",
      [consumer, key.effect, Ecto.UUID.dump!(key.event_id), key.event_version]
    )
  end

  defp delete_stored(consumer),
    do: Repo.query!("DELETE FROM domain_events.one_time_effects WHERE consumer = $1", [consumer])

  defp key, do: %{effect: @effect, event_id: Ecto.UUID.generate(), event_version: @event_version}

  defp claimant, do: Ecto.UUID.generate()

  defp unique_consumer, do: "consumer_#{System.unique_integer([:positive])}"
end
