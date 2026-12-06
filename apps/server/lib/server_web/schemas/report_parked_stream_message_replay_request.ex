defmodule ServerWeb.Schemas.ReportParkedStreamMessageReplayRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "ReportParkedStreamMessageReplayRequest",
      description:
        "How the consumer's replay of a parked stream message went, once it handled the replay message its stream sent.",
      type: :object,
      properties: %{
        outcome: %Schema{
          type: :string,
          enum: ["handled", "failed"],
          description:
            "handled: the consumer dispatched it to its handlers (a handler failure, which the consumer logs, still counts as handled, as on the stream); the record closes as replayed. failed: the consumer could not handle it (it could not decode it, or the replay crashed); the record opens again."
        },
        replay: %Schema{
          type: :integer,
          minimum: 1,
          description:
            "The number of the replay whose outcome this is, as the replay message gave it. The outcome of an earlier replay than the one a Janus admin asked for last is refused with 409."
        },
        error: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 8000,
          description:
            "Why the replay failed, at most 8000 characters. Required when the outcome is failed."
        }
      },
      required: [:outcome, :replay],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
