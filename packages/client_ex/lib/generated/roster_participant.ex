defmodule Janus.Client.RosterParticipant do
  @moduledoc """
  Provides struct and type for a RosterParticipant
  """

  @type t :: %__MODULE__{
          discord_user_id: String.t() | nil,
          display_name: String.t(),
          person_id: String.t(),
          status: String.t()
        }

  defstruct [:discord_user_id, :display_name, :person_id, :status]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      discord_user_id: {:union, [:string, :null]},
      display_name: :string,
      person_id: {:string, "uuid"},
      status: {:enum, ["interested", "going"]}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:discord_user_id, :display_name, :person_id, :status]
  end
end
