defmodule ServerWeb.RenderValidationErrors do
  @moduledoc """
  Answers a request whose body or parameters the API spec refuses with
  `422` and a `ValidationErrorResponse`: one entry per field, with the JSON
  pointer to it and why it was refused. `OpenApiSpex.Plug.CastAndValidate`
  calls it with the cast errors; controllers call `call/2` with the same
  shape for a rule the domain refused.
  """

  @behaviour Plug

  import Plug.Conn

  alias Plug.Conn.Status
  alias Server.DiscordIntegration.Domain.ChannelId
  alias Server.DiscordIntegration.Domain.DiscordServerId
  alias Server.Identity.Domain.DiscordServerId, as: ActingServerId
  alias Server.Identity.Domain.DiscordUserId
  alias ServerWeb.StreamPosition

  # The fields checked with a Discord ID's generated pattern, each with the
  # domain type whose rule/0 says in words what the pattern means.
  @snowflake_fields %{
    discord_user_id: DiscordUserId,
    discord_server_id: DiscordServerId,
    forum_channel_id: ChannelId
  }

  @typedoc "A refused field: the JSON pointer to it and the reason."
  @type field_error :: %{pointer: String.t(), message: String.t()}

  @impl Plug
  def init(errors), do: errors

  @impl Plug
  def call(conn, errors) when is_list(errors) do
    fields = errors |> Enum.reject(&summary?(&1, errors)) |> Enum.map(&field_error/1)

    conn
    |> put_status(:unprocessable_entity)
    |> Phoenix.Controller.json(%{
      errors: %{detail: Status.reason_phrase(422), fields: fields}
    })
  end

  # A field whose schema is a `oneOf`, as a nullable schedule's is, is
  # refused twice when no member validates it: once for the `oneOf`, then
  # once more for each field of its members that was refused, which name
  # the field the client must change. The first only sums those up, so it
  # is left out when they are there: errors at its own path (a value of
  # the wrong type) or under it. A `oneOf` that more than one member
  # validates is kept, since the errors under it are not why it failed,
  # and so is one at the body's root, under which every path lies, a path
  # parameter's included, so no error can be told to be its members'.
  defp summary?(%OpenApiSpex.Cast.Error{reason: :one_of, path: []}, _errors), do: false

  defp summary?(
         %OpenApiSpex.Cast.Error{
           reason: :one_of,
           path: path,
           meta: %{valid_schemas: [], failed_schemas: [_failed | _others]}
         },
         errors
       ),
       do: Enum.any?(errors, &within?(&1, path))

  defp summary?(_error, _errors), do: false

  defp within?(%OpenApiSpex.Cast.Error{reason: reason, path: path}, summary_path)
       when reason != :one_of,
       do: List.starts_with?(path, summary_path)

  defp within?(_error, _summary_path), do: false

  # OpenApiSpex's message for a broken pattern quotes the regular
  # expression, which for a Discord ID is twenty generated alternatives:
  # the client reads the rule in words instead. A path parameter's error
  # has the parameter's name as its path, as a body field's has the
  # field's, so the pointer to a refused Discord server ID in the path is
  # /discord_server_id.
  defp field_error(%OpenApiSpex.Cast.Error{reason: :invalid_format, path: [field]} = error)
       when is_map_key(@snowflake_fields, field) do
    %{pointer: OpenApiSpex.path_to_string(error), message: @snowflake_fields[field].rule()}
  end

  defp field_error(%OpenApiSpex.Cast.Error{
         reason: :invalid_format,
         path: [:server, :discord_server_id]
       }),
       do: %{pointer: "/server/discord_server_id", message: ActingServerId.rule()}

  # A stream position's pattern says its digit counts only: the client
  # reads every form the stream takes, in words.
  defp field_error(%OpenApiSpex.Cast.Error{reason: :invalid_format, path: [:position]}),
    do: %{pointer: "/position", message: position_rule()}

  defp field_error(%OpenApiSpex.Cast.Error{} = error),
    do: %{pointer: OpenApiSpex.path_to_string(error), message: to_string(error)}

  defp field_error(%{pointer: _pointer, message: _message} = error), do: error

  @doc """
  What a stream position must be, in words, for the `message` of a refused
  one.
  """
  @spec position_rule() :: String.t()
  def position_rule, do: "a position is " <> StreamPosition.accepted_forms()
end
