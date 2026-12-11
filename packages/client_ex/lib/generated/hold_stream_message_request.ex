defmodule Janus.Client.HoldStreamMessageRequest do
  @moduledoc """
  Provides struct and type for a HoldStreamMessageRequest
  """

  @type t :: %__MODULE__{event_id: String.t(), position: String.t()}

  defstruct [:event_id, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [event_id: {:string, "uuid"}, position: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:event_id, :position]
  end
end
