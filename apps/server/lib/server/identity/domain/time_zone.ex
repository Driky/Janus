defmodule Server.Identity.Domain.TimeZone do
  @moduledoc """
  The IANA time zone a Person lives in, such as `Europe/Paris`, by its name
  as the IANA database spells it: a preference that prefills what asks for
  a zone, such as the form of a new event.

  Event Planning holds its own TimeZone for an event's zone: contexts share
  no domain types.
  """

  alias Server.Identity.Domain.DomainError

  @enforce_keys [:name]
  defstruct [:name]

  @type t :: %__MODULE__{name: String.t()}

  @doc """
  The zone named `name`, refused unless the time zone database Elixir is
  configured with (`config :elixir, :time_zone_database`) knows it, spelled
  exactly so: the database lists no names to match another letter case
  against.
  """
  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(name) when is_binary(name) do
    case DateTime.from_naive(~N[2000-01-01 00:00:00], name) do
      {:error, :time_zone_not_found} -> invalid()
      _known -> {:ok, %__MODULE__{name: name}}
    end
  end

  def new(_name), do: invalid()

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(name) do
    case new(name) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  defp invalid,
    do: {:error, {:invalid, "a time zone is an IANA time zone name, such as Europe/Paris"}}
end
