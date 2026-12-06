defmodule Janus.Client.EventDrafted do
  @moduledoc """
  Provides struct and type for a EventDrafted
  """

  @type t :: %__MODULE__{
          data: Janus.Client.EventDraftedData.t(),
          id: String.t(),
          occurred_at: DateTime.t(),
          type: String.t()
        }

  defstruct [:data, :id, :occurred_at, :type]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      data: {Janus.Client.EventDraftedData, :t},
      id: {:string, "uuid"},
      occurred_at: {:string, "date-time"},
      type: {:const, "EventDrafted"}
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:data, :id, :occurred_at, :type]
  end
end
