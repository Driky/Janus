defmodule Janus.Client.CompleteOneTimeEffectRequest do
  @moduledoc """
  Provides struct and type for a CompleteOneTimeEffectRequest
  """

  @type t :: %__MODULE__{effect: String.t(), event_id: String.t(), event_version: integer}

  defstruct [:effect, :event_id, :event_version]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [effect: :string, event_id: {:string, "uuid"}, event_version: :integer]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:effect, :event_id, :event_version]
  end
end
