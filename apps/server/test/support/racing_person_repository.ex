defmodule Server.Identity.RacingPersonRepository do
  @moduledoc """
  The real Postgres repository, except that a process's first lookup that
  finds no Person stops until the test lets it go on. A test starts two
  first interactions of the same member in tasks, waits until both found
  nobody, then releases them together, so both insert at once: the race two
  clicks cause, made certain instead of left to timing.

  Each task tells the process that started it (its first `$callers` entry)
  `{:found_nobody, pid}`, and waits for `:go`.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Server.Identity.Domain.PersonRepository

  alias Server.Identity.Infrastructure.EctoPersonRepository

  @impl true
  def next_id, do: EctoPersonRepository.next_id()

  @impl true
  def add(person), do: EctoPersonRepository.add(person)

  @impl true
  def exists?(person_id), do: EctoPersonRepository.exists?(person_id)

  @impl true
  def fetch(person_id), do: EctoPersonRepository.fetch(person_id)

  @impl true
  def fetch_all(person_ids), do: EctoPersonRepository.fetch_all(person_ids)

  @impl true
  def save_preferences(person), do: EctoPersonRepository.save_preferences(person)

  @impl true
  def find_by_discord_user_id(discord_user_id) do
    result = EctoPersonRepository.find_by_discord_user_id(discord_user_id)

    if result == {:error, :not_found} and Process.get(:waited_once?) != true do
      Process.put(:waited_once?, true)
      [starter | _] = Process.get(:"$callers")
      send(starter, {:found_nobody, self()})

      receive do
        :go -> :ok
      end
    end

    result
  end
end
