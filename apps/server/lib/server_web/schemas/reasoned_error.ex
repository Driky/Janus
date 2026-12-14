defmodule ServerWeb.Schemas.ReasonedError do
  @moduledoc """
  The shape of every error an operation answers with a machine-readable
  reason: the `ErrorResponse`'s, `{"errors": {"detail": "..."}}`, plus
  `errors.reason`, one of the values that operation names, which a client
  tells its refusals apart by. Each such schema is a module of its own,
  built with `schema/4`, so an operation promises only the reasons it
  answers.
  """

  alias OpenApiSpex.Schema

  @doc """
  The schema of an error with a reason, as `OpenApiSpex.schema/2` takes it:
  `title` and `description` are the schema's own, `reasons` the values of
  `errors.reason`, and `reasons_description` what each one means.
  """
  @spec schema(String.t(), String.t(), [String.t(), ...], String.t()) :: map()
  def schema(title, description, reasons, reasons_description) do
    %{
      title: title,
      description: description,
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{type: :string, enum: reasons, description: reasons_description}
          },
          required: [:detail, :reason],
          additionalProperties: false
        }
      },
      required: [:errors],
      additionalProperties: false
    }
  end
end
