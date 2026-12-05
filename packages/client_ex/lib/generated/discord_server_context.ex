defmodule Janus.Client.DiscordServerContext do
  @moduledoc """
  Provides struct and type for a DiscordServerContext
  """

  @type t :: %__MODULE__{administrator: boolean, discord_server_id: String.t()}

  defstruct [:administrator, :discord_server_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [administrator: :boolean, discord_server_id: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:administrator, :discord_server_id]
  end
end
