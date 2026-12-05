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

  defp field_error(%OpenApiSpex.Cast.Error{} = error),
    do: %{pointer: OpenApiSpex.path_to_string(error), message: to_string(error)}

  defp field_error(%{pointer: _pointer, message: _message} = error), do: error
end
