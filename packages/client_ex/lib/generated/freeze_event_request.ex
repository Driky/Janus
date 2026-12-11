defmodule Janus.Client.FreezeEventRequest do
  @moduledoc """
  Provides struct and type for a FreezeEventRequest
  """

  @type t :: %__MODULE__{error: String.t(), event_id: String.t(), position: String.t()}

  defstruct [:error, :event_id, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [error: :string, event_id: {:string, "uuid"}, position: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:error, :event_id, :position]
  end
end
