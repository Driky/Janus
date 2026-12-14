defmodule ServerWeb.EventResponses do
  @moduledoc """
  The responses several operations on an event describe in the same words,
  each written once here, as `OpenApiSpex.ControllerSpecs`'s `operation`
  takes a response: an event the acting Person may not see, and a Person
  who does not organize it. An operation whose answer says anything else
  writes its own.
  """

  alias ServerWeb.Schemas.ErrorResponse

  @typedoc "A response as `operation` takes it: its description, media type and schema."
  @type response :: {String.t(), String.t(), module()}

  @doc """
  The 404 of an operation only an event's organizers may see refused: no
  event has the ID, or it is a draft, cancelled or not, that the acting
  Person does not organize.
  """
  @spec hidden_event() :: response()
  def hidden_event do
    {"No event has this ID, or it is a draft, cancelled or not, the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
     "application/json", ErrorResponse}
  end

  @doc """
  The 404 of an operation a draft never takes from anyone but its
  organizers: no event has the ID, or it is a draft the acting Person does
  not organize.
  """
  @spec hidden_draft() :: response()
  def hidden_draft do
    {"No event has this ID, or it is a draft the acting Person may not see: a draft is private to its organizers until it is published. Nothing is recorded",
     "application/json", ErrorResponse}
  end

  @doc """
  The 403 of an operation only an event's organizers do, answered to a
  Person who sees the published event without organizing it. `what_they_do`
  completes "only its organizers ...", such as "set its date".
  """
  @spec not_an_organizer(String.t()) :: response()
  def not_an_organizer(what_they_do) do
    {"The acting Person does not organize the event, which they may see since it is published: only its organizers #{what_they_do}, whatever their role in its Discord server. Nothing is recorded",
     "application/json", ErrorResponse}
  end
end
