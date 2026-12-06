defmodule Janus.Client.PublishEventRequest do
  @moduledoc """
  Provides struct and type for a PublishEventRequest
  """

  @type t :: %__MODULE__{
          acting_person_id: String.t(),
          server: Janus.Client.DiscordServerContext.t() | nil
        }

  defstruct [:acting_person_id, :server]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, server: {Janus.Client.DiscordServerContext, :t}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id]
  end
end
