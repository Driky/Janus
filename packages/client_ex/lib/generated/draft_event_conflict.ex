defmodule Janus.Client.DraftEventConflict do
  @moduledoc """
  Provides struct and type for a DraftEventConflict
  """

  @type t :: %__MODULE__{errors: Janus.Client.DraftEventConflictErrors.t()}

  defstruct [:errors]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [errors: {Janus.Client.DraftEventConflictErrors, :t}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:errors]
  end
end
