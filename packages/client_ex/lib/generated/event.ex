defmodule Janus.Client.Event do
  @moduledoc """
  Provides struct and type for a Event
  """

  @type t :: %__MODULE__{
          date: Date.t() | nil,
          description: String.t(),
          discord_server_id: String.t(),
          event_id: String.t(),
          organizer_ids: [String.t()],
          status: String.t(),
          title: String.t()
        }

  defstruct [:date, :description, :discord_server_id, :event_id, :organizer_ids, :status, :title]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      date: {:union, [{:string, "date"}, :null]},
      description: :string,
      discord_server_id: :string,
      event_id: {:string, "uuid"},
      organizer_ids: [string: "uuid"],
      status:
        {:enum,
         [
           "draft",
           "gauging_interest",
           "picking_a_date",
           "scheduled",
           "took_place",
           "settling_up",
           "done",
           "cancelled"
         ]},
      title: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:date, :description, :discord_server_id, :event_id, :organizer_ids, :status, :title]
  end
end
