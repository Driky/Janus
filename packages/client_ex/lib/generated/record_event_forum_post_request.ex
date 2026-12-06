defmodule Janus.Client.RecordEventForumPostRequest do
  @moduledoc """
  Provides struct and type for a RecordEventForumPostRequest
  """

  @type t :: %__MODULE__{post_id: String.t()}

  defstruct [:post_id]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [post_id: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:post_id]
  end
end
