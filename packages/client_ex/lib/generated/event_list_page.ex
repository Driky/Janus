defmodule Janus.Client.EventListPage do
  @moduledoc """
  Provides struct and type for a EventListPage
  """

  @type t :: %__MODULE__{
          events: [Janus.Client.EventListEntry.t()],
          has_newer: boolean,
          has_older: boolean
        }

  defstruct [:events, :has_newer, :has_older]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [events: [{Janus.Client.EventListEntry, :t}], has_newer: :boolean, has_older: :boolean]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:events, :has_newer, :has_older]
  end
end
