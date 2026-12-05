defmodule Janus.Client.ForumChannelResponse do
  @moduledoc """
  Provides struct and type for a ForumChannelResponse
  """

  @type t :: %__MODULE__{discord_server_id: String.t(), forum_channel_id: String.t()}

  defstruct [:discord_server_id, :forum_channel_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [discord_server_id: :string, forum_channel_id: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:discord_server_id, :forum_channel_id]
  end
end
