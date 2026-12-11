defmodule Janus.Client.ClaimOneTimeEffectRequest do
  @moduledoc """
  Provides struct and type for a ClaimOneTimeEffectRequest
  """

  @type t :: %__MODULE__{
          claimant: String.t(),
          effect: String.t(),
          event_id: String.t(),
          event_version: integer,
          lease_seconds: integer
        }

  defstruct [:claimant, :effect, :event_id, :event_version, :lease_seconds]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      claimant: :string,
      effect: :string,
      event_id: {:string, "uuid"},
      event_version: :integer,
      lease_seconds: :integer
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:claimant, :effect, :event_id, :event_version, :lease_seconds]
  end
end
