defmodule Janus.Client.DatePollNoLeader do
  @moduledoc """
  Provides struct and type for a DatePollNoLeader
  """

  @type t :: %__MODULE__{kind: String.t()}

  defstruct [:kind]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [kind: {:const, "none"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:kind]
  end
end
