defmodule Janus.Client.SetForumChannelRequest do
  @moduledoc """
  Provides struct and type for a SetForumChannelRequest
  """

  @type t :: %__MODULE__{forum_channel_id: String.t()}

  defstruct [:forum_channel_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [forum_channel_id: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:forum_channel_id]
  end
end
