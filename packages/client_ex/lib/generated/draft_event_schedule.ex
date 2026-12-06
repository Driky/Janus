defmodule Janus.Client.DraftEventSchedule do
  @moduledoc """
  Provides struct and type for a DraftEventSchedule
  """

  @type t :: %__MODULE__{
          duration_minutes: integer,
          starts_at_local: String.t(),
          time_zone: String.t()
        }

  defstruct [:duration_minutes, :starts_at_local, :time_zone]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [duration_minutes: :integer, starts_at_local: :string, time_zone: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:duration_minutes, :starts_at_local, :time_zone]
  end
end
