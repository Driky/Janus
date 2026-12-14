defmodule Janus.Client.DatePollClearLeader do
  @moduledoc """
  Provides struct and type for a DatePollClearLeader
  """

  @type t :: %__MODULE__{kind: String.t(), option_id: String.t()}

  defstruct [:kind, :option_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [kind: {:const, "clear_leader"}, option_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:kind, :option_id]
  end
end
