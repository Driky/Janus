defmodule Janus.Client.EventForumPost do
  @moduledoc """
  Provides struct and type for a EventForumPost
  """

  @type t :: %__MODULE__{forum_channel_id: String.t(), post_id: String.t() | nil}

  defstruct [:forum_channel_id, :post_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [forum_channel_id: :string, post_id: {:union, [:string, :null]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:forum_channel_id, :post_id]
  end
end
