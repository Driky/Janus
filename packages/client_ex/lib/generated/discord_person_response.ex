defmodule Janus.Client.DiscordPersonResponse do
  @moduledoc """
  Provides struct and type for a DiscordPersonResponse
  """

  @type t :: %__MODULE__{created: boolean, person_id: String.t()}

  defstruct [:created, :person_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [created: :boolean, person_id: {:string, "uuid"}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:created, :person_id]
  end
end
