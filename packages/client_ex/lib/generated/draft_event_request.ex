defmodule Janus.Client.DraftEventRequest do
  @moduledoc """
  Provides struct and type for a DraftEventRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          date: Date.t(),
          description: String.t(),
          server: Janus.Client.DiscordServerContext.t(),
          title: String.t()
        }

  defstruct [:acting_person_id, :date, :description, :server, :title]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      acting_person_id: {:string, "uuid"},
      date: {:string, "date"},
      description: :string,
      server: {Janus.Client.DiscordServerContext, :t},
      title: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id, :date, :description, :server, :title]
  end
end
