defmodule Janus.Client.CancelEventConflictErrors do
  @moduledoc """
  Provides struct and type for a CancelEventConflictErrors
  """

  @type t :: %__MODULE__{detail: String.t(), reason: String.t()}

  defstruct [:detail, :reason]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [detail: :string, reason: {:enum, ["already_took_place", "no_longer_a_draft"]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:detail, :reason]
  end
end
