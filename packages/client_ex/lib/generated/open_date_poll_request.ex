defmodule Janus.Client.OpenDatePollRequest do
  @moduledoc """
  Provides struct and type for a OpenDatePollRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          auto_accept: boolean | nil,
          bump_every_day: boolean,
          deadline_at_local: String.t(),
          duration_minutes: integer,
          options: [Janus.Client.OpenDatePollRequestOptions.t()],
          time_zone: String.t()
        }

  defstruct [
    :acting_person_id,
    :auto_accept,
    :bump_every_day,
    :deadline_at_local,
    :duration_minutes,
    :options,
    :time_zone
  ]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      acting_person_id: {:string, "uuid"},
      auto_accept: :boolean,
      bump_every_day: :boolean,
      deadline_at_local: :string,
      duration_minutes: :integer,
      options: [{Janus.Client.OpenDatePollRequestOptions, :t}],
      time_zone: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [
      :acting_person_id,
      :bump_every_day,
      :deadline_at_local,
      :duration_minutes,
      :options,
      :time_zone
    ]
  end
end
