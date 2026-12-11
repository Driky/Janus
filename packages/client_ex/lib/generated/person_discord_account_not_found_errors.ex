defmodule Janus.Client.PersonDiscordAccountNotFoundErrors do
  @moduledoc """
  Provides struct and type for a PersonDiscordAccountNotFoundErrors
  """

  @type t :: %__MODULE__{detail: String.t(), reason: String.t()}

  defstruct [:detail, :reason]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [detail: :string, reason: {:const, "person_not_found"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:detail, :reason]
  end
end
