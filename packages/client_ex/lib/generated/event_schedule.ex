defmodule Janus.Client.EventSchedule do
  @moduledoc """
  Provides struct and type for a EventSchedule
  """

  @type t :: %__MODULE__{
          duration_minutes: integer,
          ends_at: DateTime.t(),
          starts_at: DateTime.t(),
          tentative: boolean,
          time_zone: String.t()
        }

  defstruct [:duration_minutes, :ends_at, :starts_at, :tentative, :time_zone]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      duration_minutes: :integer,
      ends_at: {:string, "date-time"},
      starts_at: {:string, "date-time"},
      tentative: :boolean,
      time_zone: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:duration_minutes, :ends_at, :starts_at, :tentative, :time_zone]
  end
end
