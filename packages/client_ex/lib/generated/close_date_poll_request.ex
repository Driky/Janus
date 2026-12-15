defmodule Janus.Client.CloseDatePollRequest do
  @moduledoc """
  Provides struct and type for a CloseDatePollRequest
  """

  @type t :: %__MODULE__{acting_person_id: String.t(), date_poll_id: String.t()}

  defstruct [:acting_person_id, :date_poll_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, date_poll_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id, :date_poll_id]
  end
end
