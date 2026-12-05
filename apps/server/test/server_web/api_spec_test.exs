defmodule ServerWeb.ApiSpecTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.{Operation, PathItem, Reference, Response}
  alias ServerWeb.ApiSpec

  # Every route under /api takes a client's API token, so every operation in
  # the contract must say so, including one a later controller adds.
  test "every operation requires the bearer token and documents its 401" do
    bearer_requirement = [%{"bearerAuth" => []}]
    unauthorized_status = 401
    error_schema_ref = "#/components/schemas/ErrorResponse"
    spec = ApiSpec.spec()

    operations =
      for {path, %PathItem{} = item} <- spec.paths,
          {method, %Operation{} = operation} <- Map.from_struct(item) do
        {"#{method} #{path}", operation}
      end

    actual =
      for {name, operation} <- operations do
        schema_ref = json_schema_ref(operation.responses[unauthorized_status])
        {name, operation.security || spec.security, schema_ref}
      end

    expected =
      for {name, _operation} <- operations, do: {name, bearer_requirement, error_schema_ref}

    assert operations != []
    assert actual == expected
  end

  defp json_schema_ref(%Response{content: %{"application/json" => media_type}}) do
    case media_type.schema do
      %Reference{"$ref": schema_ref} -> schema_ref
      other -> other
    end
  end

  defp json_schema_ref(response), do: response
end
