defmodule Janus.Client.ParkedStreamMessageReplay do
  @moduledoc """
  Provides struct and type for a ParkedStreamMessageReplay
  """

  @type t :: %__MODULE__{
          domain_event:
            Janus.Client.EventCancelled.t()
            | Janus.Client.EventDrafted.t()
            | Janus.Client.EventPublished.t()
            | Janus.Client.RosterChanged.t(),
          position: String.t()
        }

  defstruct [:domain_event, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      domain_event:
        {:union,
         [
           {Janus.Client.EventCancelled, :t},
           {Janus.Client.EventDrafted, :t},
           {Janus.Client.EventPublished, :t},
           {Janus.Client.RosterChanged, :t}
         ]},
      position: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:domain_event, :position]
  end
end
