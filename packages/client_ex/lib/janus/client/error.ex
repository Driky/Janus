defmodule Janus.Client.Error do
  @moduledoc """
  Why a call to the server failed, as every operation of `Janus.Client` returns
  it in `{:error, error}`.

  `reason` says what went wrong, so a caller can tell the cases apart without
  parsing text:

    * `:missing_base_url`: the caller passed no `:base_url` option.
    * `:unreachable`: the request did not reach the server, for example a
      refused connection or a host that does not resolve.
    * `:timeout`: the server did not answer within the time budget.
    * `:request_crashed`: the process that sends the request raised or
      exited, for example on a base URL Req cannot parse or a port out of
      range; `details` holds the formatted exception or exit.
    * `{:error_response, status}`: the server answered with a status outside
      200 to 299 that the operation declares a response for, itself, through
      the range response of its class (such as `5XX`) or through its
      `default` response. `details` holds the body decoded into
      that response's type when it matches, the raw body otherwise.
    * `{:unexpected_status, status}`: the server answered with a status the
      operation does not list.
    * `:invalid_body`: the body is not JSON, or does not match the response
      schema.
    * `:unsupported_type`: the response schema uses a type form the client
      cannot decode yet.
    * `:unknown_event_type`: a domain event's `type` names no domain event
      this client knows (`Janus.Client.DomainEvents.decode/1`); `details` is
      `%{type: type}`. The server deploys before its clients, so it can
      publish a domain event a client does not know yet: skip it rather
      than fail.

  `details` holds what explains it, for logs: the transport error, the body,
  or a description of the mismatch. Never show it to end users.
  """

  @enforce_keys [:reason]
  defstruct [:reason, :details]

  @type reason ::
          :missing_base_url
          | :unreachable
          | :timeout
          | :request_crashed
          | {:error_response, non_neg_integer()}
          | {:unexpected_status, non_neg_integer()}
          | :invalid_body
          | :unsupported_type
          | :unknown_event_type

  @type t :: %__MODULE__{reason: reason(), details: term()}
end
