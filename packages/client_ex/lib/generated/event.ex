defmodule Janus.Client.Event do
  @moduledoc """
  Provides struct and type for a Event
  """

  @type t :: %__MODULE__{
          description: String.t(),
          discord_server_id: String.t(),
          event_id: String.t(),
          forum_post: Janus.Client.EventForumPost.t() | nil,
          frozen: boolean,
          mode: String.t(),
          organizer_ids: [String.t()],
          organizers: [Janus.Client.EventOrganizer.t()],
          participation_counts: Janus.Client.EventParticipationCounts.t(),
          place: String.t() | nil,
          schedule: Janus.Client.EventSchedule.t() | nil,
          schedule_event_version: integer | nil,
          status: String.t(),
          title: String.t()
        }

  defstruct [
    :description,
    :discord_server_id,
    :event_id,
    :forum_post,
    :frozen,
    :mode,
    :organizer_ids,
    :organizers,
    :participation_counts,
    :place,
    :schedule,
    :schedule_event_version,
    :status,
    :title
  ]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      description: :string,
      discord_server_id: :string,
      event_id: {:string, "uuid"},
      forum_post: {:union, [{Janus.Client.EventForumPost, :t}, :null]},
      frozen: :boolean,
      mode: {:enum, ["fixed_date", "call_for_interest"]},
      organizer_ids: [string: "uuid"],
      organizers: [{Janus.Client.EventOrganizer, :t}],
      participation_counts: {Janus.Client.EventParticipationCounts, :t},
      place: {:union, [:string, :null]},
      schedule: {:union, [{Janus.Client.EventSchedule, :t}, :null]},
      schedule_event_version: {:union, [:integer, :null]},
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
    [
      :description,
      :discord_server_id,
      :event_id,
      :forum_post,
      :frozen,
      :mode,
      :organizer_ids,
      :organizers,
      :participation_counts,
      :place,
      :schedule,
      :schedule_event_version,
      :status,
      :title
    ]
  end
end
