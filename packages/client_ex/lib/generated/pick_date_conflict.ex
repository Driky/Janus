defmodule Janus.Client.PickDateConflict do
  @moduledoc """
  Provides struct and type for a PickDateConflict
  """

  @type t :: %__MODULE__{errors: Janus.Client.PickDateConflictErrors.t()}

  defstruct [:errors]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [errors: {Janus.Client.PickDateConflictErrors, :t}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:errors]
  end
end
