defmodule Janus.Client.StreamCrashResponse do
  @moduledoc """
  Provides struct and type for a StreamCrashResponse
  """

  @type t :: %__MODULE__{
          consumer: String.t(),
          crashes: integer,
          parked: boolean,
          position: String.t()
        }

  defstruct [:consumer, :crashes, :parked, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [consumer: :string, crashes: :integer, parked: :boolean, position: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:consumer, :crashes, :parked, :position]
  end
end
