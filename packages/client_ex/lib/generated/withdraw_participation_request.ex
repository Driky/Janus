defmodule Janus.Client.WithdrawParticipationRequest do
  @moduledoc """
  Provides struct and type for a WithdrawParticipationRequest
  """

  @type t :: %__MODULE__{acting_person_id: String.t()}

  defstruct [:acting_person_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id]
  end
end
