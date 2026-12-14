defmodule Janus.Client.DatePollTie do
  @moduledoc """
  Provides struct and type for a DatePollTie
  """

  @type t :: %__MODULE__{kind: String.t(), option_ids: [String.t()]}

  defstruct [:kind, :option_ids]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [kind: {:const, "tie"}, option_ids: [string: "uuid"]]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:kind, :option_ids]
  end
end
