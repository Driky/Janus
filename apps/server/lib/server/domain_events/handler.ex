defmodule Server.DomainEvents.Handler do
  @moduledoc """
  An in-process handler of a domain event. It lives in a context's
  Infrastructure layer and is listed in
  `Server.Application.DomainEventHandlers`.

  It is best effort: it runs once its domain event's command has
  committed, and it is lost if the node dies before that. Keep it
  idempotent all the same, using `event_id`, the envelope ID, to tell a
  repeated domain event from a new one, and give every
  outbound call it makes a timeout of its own: the bus's timeout is only
  the backstop.
  """

  alias Server.DomainEvents.Published

  @doc "Handles one published domain event. Only `:ok` is success: `{:error, reason}`, or any other return, counts as a failure."
  @callback handle(Published.t()) :: :ok | {:error, term()}
end
