defmodule Janus.Client.SetForumChannelRequest do
  @moduledoc """
  Provides struct and type for a SetForumChannelRequest
  """

  @type t :: %__MODULE__{
          discord_user_id: String.t(),
          display_name: String.t(),
          forum_channel_id: String.t(),
          server: Janus.Client.DiscordServerContext.t()
        }

  defstruct [:discord_user_id, :display_name, :forum_channel_id, :server]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      discord_user_id: :string,
      display_name: :string,
      forum_channel_id: :string,
      server: {Janus.Client.DiscordServerContext, :t}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:discord_user_id, :display_name, :forum_channel_id, :server]
  end
end
