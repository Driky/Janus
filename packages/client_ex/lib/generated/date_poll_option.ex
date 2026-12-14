defmodule Janus.Client.DatePollOption do
  @moduledoc """
  Provides struct and type for a DatePollOption
  """

  @type t :: %__MODULE__{
          id: String.t(),
          if_needed_count: integer,
          starts_at: DateTime.t(),
          yes_count: integer
        }

  defstruct [:id, :if_needed_count, :starts_at, :yes_count]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      id: {:string, "uuid"},
      if_needed_count: :integer,
      starts_at: {:string, "date-time"},
      yes_count: :integer
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:id, :if_needed_count, :starts_at, :yes_count]
  end
end
