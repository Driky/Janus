defmodule Server.Identity.Application.RememberTimeZone do
  @moduledoc """
  Remembers the IANA time zone a Person lives in, a preference that
  prefills what asks for a zone, such as the form of a new event. The web
  layer calls it with the zone of each event the Person drafts with one,
  a fixed or a tentative date: a call for interest with no date has none,
  and leaves the Person's as it is.

  It replaces the zone the Person remembers (`:replace`), or, asked to
  keep it (`:keep`), remembers the zone only when they remember none yet:
  the web layer keeps it when it answers a retried draft, so a late retry
  of an older draft cannot put back the zone of a newer one, while a
  retry whose first request died before remembering still remembers it.
  """

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Domain.TimeZone

  @typedoc "Which field broke a rule, and the rule; or no Person has the ID."
  @type error :: {:invalid, :person_id | :time_zone, message :: String.t()} | :not_found

  @typedoc "What to do with a zone the Person remembers already."
  @type when_remembered :: :replace | :keep

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), term(), term(), when_remembered()) :: :ok | {:error, error()}
  def run(persons, person_id, time_zone, when_remembered) do
    with {:ok, person_id} <- valid(:person_id, PersonId.new(person_id)),
         {:ok, time_zone} <- valid(:time_zone, TimeZone.new(time_zone)),
         {:ok, person} <- persons.fetch(person_id) do
      remember(persons, person, time_zone, when_remembered)
    end
  end

  # Kept, nothing is saved, so the zone read is never written back over
  # one remembered since.
  defp remember(_persons, %Person{time_zone: %TimeZone{}}, _time_zone, :keep), do: :ok

  defp remember(persons, person, time_zone, _when_remembered),
    do: person |> Person.remember_time_zone(time_zone) |> persons.save_preferences()

  defp valid(_field, {:ok, value}), do: {:ok, value}
  defp valid(field, {:error, {:invalid, message}}), do: {:error, {:invalid, field, message}}
end
