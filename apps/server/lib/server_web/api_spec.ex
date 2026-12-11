defmodule ServerWeb.ApiSpec do
  @moduledoc """
  The server's OpenAPI document, the single contract between the server and
  its two clients.

  Paths come from the router: every route whose controller declares an
  operation with `OpenApiSpex.ControllerSpecs` is part of the contract, and
  routes without one (such as `/health`) are left out. `mix api.spec` writes
  this document to `api/openapi.json`.

  Every operation requires a client's API token, sent as a bearer token
  (`ServerWeb.RequireApiToken` checks it). The document says so once, at its
  top level, and adds the `401` response to every operation itself, so a
  controller cannot leave either out.

  It adds the other answers the router's `/api` pipelines give before any
  controller runs the same way: `406` to every operation, for a request
  whose `Accept` header takes none of the formats the operation answers in
  (`accepts`), naming the media types of the operation's successful
  responses, and `413` to every operation that takes a request body, for a
  body over the limit of `Plug.Parsers` in the router.
  """

  @behaviour OpenApiSpex.OpenApi

  alias OpenApiSpex.{
    Components,
    Header,
    Info,
    OpenApi,
    Operation,
    PathItem,
    Paths,
    Response,
    Schema,
    SecurityScheme
  }

  alias ServerWeb.Schemas.{ErrorResponse, FrozenEventResumeNotice, ParkedStreamMessageReplay}

  @title "Janus API"
  @version Mix.Project.config()[:version]

  @security_scheme "bearerAuth"
  @unauthorized_status 401
  @not_acceptable_status 406
  @content_too_large_status 413

  @impl OpenApi
  def spec do
    %OpenApi{
      info: %Info{title: @title, version: @version},
      paths: ServerWeb.Router |> Paths.from_router() |> Map.new(&with_pipeline_responses/1),
      components: %Components{
        # The data of the stream's replay and resume messages: no operation
        # returns them, since OpenAPI 3.0 cannot describe the messages of a
        # stream.
        schemas: %{
          "ParkedStreamMessageReplay" => ParkedStreamMessageReplay.schema(),
          "FrozenEventResumeNotice" => FrozenEventResumeNotice.schema()
        },
        securitySchemes: %{
          @security_scheme => %SecurityScheme{
            type: "http",
            scheme: "bearer",
            description:
              "A client's API token. Each client (the bot, the web app) has its own, so one can be rotated or revoked without the other."
          }
        }
      },
      security: [%{@security_scheme => []}]
    }
    |> OpenApiSpex.resolve_schema_modules()
  end

  defp with_pipeline_responses({path, %PathItem{} = item}) do
    item =
      item
      |> Map.from_struct()
      |> Map.new(fn
        {method, %Operation{} = operation} -> {method, add_pipeline_responses(operation)}
        field -> field
      end)

    {path, struct!(PathItem, item)}
  end

  @doc """
  Adds to `operation` the responses the router's `/api` pipelines can give
  before its controller runs: `401`, `406` naming the media types of its
  successful responses, and `413` when it takes a request body. `spec/0`
  runs it on every operation.
  """
  @spec add_pipeline_responses(Operation.t()) :: Operation.t()
  def add_pipeline_responses(%Operation{responses: responses} = operation) do
    unauthorized =
      Operation.response("The request has no valid API token", "application/json", ErrorResponse,
        headers: %{
          "WWW-Authenticate" => %Header{
            description: "Always `Bearer`, the scheme the API token is sent with (RFC 6750).",
            schema: %Schema{type: :string}
          }
        }
      )

    not_acceptable =
      Operation.response(not_acceptable_description(operation), "application/json", ErrorResponse)

    responses =
      responses
      |> Map.put_new(@unauthorized_status, unauthorized)
      |> Map.put_new(@not_acceptable_status, not_acceptable)
      |> with_content_too_large_response(operation)

    %{operation | responses: responses}
  end

  # Names the formats of the operation's successful responses, the ones its
  # route's `accepts` takes, as code spans: "`application/json`". An
  # operation whose successful responses have no body (a 204) has none to
  # name, though `accepts` still applies to it.
  defp not_acceptable_description(%Operation{} = operation) do
    refusal = "The request's Accept header takes none of the formats this operation answers in"

    case success_media_types(operation) do
      [] -> refusal
      media_types -> refusal <> ": " <> Enum.join(media_types, ", ")
    end
  end

  defp success_media_types(%Operation{responses: responses}) do
    media_types =
      for {status, %Response{content: content}} when status in 200..299 <- responses,
          media_type <- Map.keys(content || %{}),
          uniq: true,
          do: "`" <> media_type <> "`"

    Enum.sort(media_types)
  end

  defp with_content_too_large_response(responses, %Operation{requestBody: nil}), do: responses

  defp with_content_too_large_response(responses, %Operation{}) do
    content_too_large =
      Operation.response(
        "The request body is larger than the server reads",
        "application/json",
        ErrorResponse
      )

    Map.put_new(responses, @content_too_large_status, content_too_large)
  end
end
