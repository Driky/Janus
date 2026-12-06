defmodule ServerWeb.Schemas.ReportStreamCrashRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.StreamPosition

  OpenApiSpex.schema(
    %{
      title: "ReportStreamCrashRequest",
      description:
        "A crash of a consumer's stream process while it handled the stream message at a position.",
      type: :object,
      properties: %{
        position: %Schema{
          type: :string,
          pattern: StreamPosition.pattern(),
          description:
            "The opaque position token of the stream message the consumer crashed on, as the stream sent it as the message's id, read as the stream reads Last-Event-ID."
        },
        error: %Schema{
          type: :string,
          minLength: 1,
          maxLength: 8000,
          description:
            "The crash, formatted by the consumer without the arguments of its stack frames, at most 8000 characters: the server truncates nothing, so the consumer cuts a longer one short."
        }
      },
      required: [:position, :error],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end
