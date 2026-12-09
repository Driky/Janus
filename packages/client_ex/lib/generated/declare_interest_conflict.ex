defmodule Janus.Client.DeclareInterestConflict do
  @moduledoc """
  Provides struct and type for a DeclareInterestConflict
  """

  @type t :: %__MODULE__{errors: Janus.Client.DeclareInterestConflictErrors.t()}

  defstruct [:errors]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [errors: {Janus.Client.DeclareInterestConflictErrors, :t}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:errors]
  end
end
