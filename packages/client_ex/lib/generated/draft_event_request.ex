defmodule Janus.Client.DraftEventRequest do
  @moduledoc """
  Provides struct and type for a DraftEventRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          description: String.t(),
          drafted_again_from: String.t() | nil,
          idempotency_key: String.t(),
          mode: String.t() | nil,
          schedule: Janus.Client.DraftEventSchedule.t() | nil,
          server: Janus.Client.DiscordServerContext.t(),
          title: String.t()
        }

  defstruct [
    :acting_person_id,
    :description,
    :drafted_again_from,
    :idempotency_key,
    :mode,
    :schedule,
    :server,
    :title
  ]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      acting_person_id: {:string, "uuid"},
      description: :string,
      drafted_again_from: {:union, [{:string, "uuid"}, :null]},
      idempotency_key: :string,
      mode: {:enum, ["fixed_date", "call_for_interest"]},
      schedule: {:union, [{Janus.Client.DraftEventSchedule, :t}, :null]},
      server: {Janus.Client.DiscordServerContext, :t},
      title: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id, :description, :idempotency_key, :schedule, :server, :title]
  end
end
