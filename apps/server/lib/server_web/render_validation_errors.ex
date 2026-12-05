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
  alias Server.Identity.Domain.DiscordServerId
  alias Server.Identity.Domain.DiscordUserId

  @typedoc "A refused field: the JSON pointer to it and the reason."
  @type field_error :: %{pointer: String.t(), message: String.t()}

  @impl Plug
  def init(errors), do: errors

  @impl Plug
  def call(conn, errors) when is_list(errors) do
    fields = Enum.map(errors, &field_error/1)

    conn
    |> put_status(:unprocessable_entity)
    |> Phoenix.Controller.json(%{
      errors: %{detail: Status.reason_phrase(422), fields: fields}
    })
  end

  # OpenApiSpex's message for a broken pattern quotes the regular
  # expression, which for a Discord ID is twenty generated alternatives:
  # the client reads the rule in words instead.
  defp field_error(%OpenApiSpex.Cast.Error{reason: :invalid_format, path: [:discord_user_id]}),
    do: %{pointer: "/discord_user_id", message: DiscordUserId.rule()}

  defp field_error(%OpenApiSpex.Cast.Error{
         reason: :invalid_format,
         path: [:server, :discord_server_id]
       }),
       do: %{pointer: "/server/discord_server_id", message: DiscordServerId.rule()}

  defp field_error(%OpenApiSpex.Cast.Error{} = error),
    do: %{pointer: OpenApiSpex.path_to_string(error), message: to_string(error)}

  defp field_error(%{pointer: _pointer, message: _message} = error), do: error
end
