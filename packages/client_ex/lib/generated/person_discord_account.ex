defmodule Janus.Client.PersonDiscordAccount do
  @moduledoc """
  Provides struct and type for a PersonDiscordAccount
  """

  @type t :: %__MODULE__{discord_user_id: String.t() | nil}

  defstruct [:discord_user_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [discord_user_id: {:union, [:string, :null]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:discord_user_id]
  end
end
