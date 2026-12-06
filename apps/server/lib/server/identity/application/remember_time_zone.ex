defmodule Server.Identity.Application.RememberTimeZone do
  @moduledoc """
  Remembers the IANA time zone a Person lives in, a preference that
  prefills what asks for a zone, such as the form of a new event. The web
  layer calls it with the zone of each event the Person drafts.
  """

  alias Server.Identity.Domain.Person
  alias Server.Identity.Domain.PersonId
  alias Server.Identity.Domain.TimeZone

  @typedoc "Which field broke a rule, and the rule; or no Person has the ID."
  @type error :: {:invalid, :person_id | :time_zone, message :: String.t()} | :not_found

  @doc """
  Runs the use case with `persons`, an implementation of
  `Server.Identity.Domain.PersonRepository`.
  """
  @spec run(module(), term(), term()) :: :ok | {:error, error()}
  def run(persons, person_id, time_zone) do
    with {:ok, person_id} <- valid(:person_id, PersonId.new(person_id)),
         {:ok, time_zone} <- valid(:time_zone, TimeZone.new(time_zone)),
         {:ok, person} <- persons.fetch(person_id) do
      person |> Person.remember_time_zone(time_zone) |> persons.save_preferences()
    end
  end

  defp valid(_field, {:ok, value}), do: {:ok, value}
  defp valid(field, {:error, {:invalid, message}}), do: {:error, {:invalid, field, message}}
end
