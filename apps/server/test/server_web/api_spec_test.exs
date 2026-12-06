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

    operations = operations(spec)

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

  # `accepts` in the /api pipelines refuses a request that takes none of the
  # operation's formats before any controller runs, so every operation can
  # answer 406.
  test "every operation documents its 406" do
    not_acceptable_status = 406
    error_schema_ref = "#/components/schemas/ErrorResponse"

    operations = operations(ApiSpec.spec())

    actual =
      for {name, operation} <- operations do
        {name, json_schema_ref(operation.responses[not_acceptable_status])}
      end

    expected = for {name, _operation} <- operations, do: {name, error_schema_ref}

    assert operations != []
    assert actual == expected
  end

  # A client reading the contract must learn which Accept header the
  # operation takes: the formats of its successful responses, no others.
  test "every operation's 406 names, in code spans, the media types of its successful responses and no others" do
    not_acceptable_status = 406
    code_span = ~r/`([^`]+)`/

    operations = operations(ApiSpec.spec())

    actual =
      for {name, operation} <- operations do
        description = operation.responses[not_acceptable_status].description
        named = code_span |> Regex.scan(description, capture: :all_but_first) |> List.flatten()
        {name, Enum.sort(named)}
      end

    expected =
      for {name, operation} <- operations do
        media_types =
          for {status, %Response{content: content}} <- operation.responses,
              status in 200..299,
              media_type <- Map.keys(content || %{}),
              do: media_type

        {name, media_types |> Enum.uniq() |> Enum.sort()}
      end

    assert operations != []
    assert actual == expected
  end

  # `accepts` still refuses a request to an operation that answers 204, as
  # resetConsumerPosition does: its 406 must read as a sentence, not end on
  # an empty list.
  test "the 406 of an operation whose successful responses have no body names no media type" do
    not_acceptable_status = 406
    no_content_status = 204

    expected_description =
      "The request's Accept header takes none of the formats this operation answers in"

    operation = %Operation{
      responses: %{no_content_status => %Response{description: "Done, nothing to return"}}
    }

    %Operation{responses: responses} = ApiSpec.add_pipeline_responses(operation)

    assert responses[not_acceptable_status].description == expected_description
  end

  # Plug.Parsers in the /api pipeline refuses a body over its limit before
  # any controller runs, so an operation that takes a body can answer 413;
  # one that takes none cannot.
  test "every operation that takes a request body, and only those, documents its 413" do
    content_too_large_status = 413
    error_schema_ref = "#/components/schemas/ErrorResponse"

    operations = operations(ApiSpec.spec())

    actual =
      for {name, operation} <- operations do
        {name, json_schema_ref(operation.responses[content_too_large_status])}
      end

    expected =
      for {name, operation} <- operations do
        {name, operation.requestBody && error_schema_ref}
      end

    assert Enum.any?(operations, fn {_name, operation} -> operation.requestBody end)
    assert actual == expected
  end

  # RequireApiToken answers every refusal with `www-authenticate: Bearer`
  # (RFC 6750), so the contract describes the header too.
  test "every operation's 401 documents the WWW-Authenticate header" do
    header_name = "WWW-Authenticate"
    unauthorized_status = 401
    expected_schema = %OpenApiSpex.Schema{type: :string}
    spec = ApiSpec.spec()

    operations = operations(spec)

    actual =
      for {name, operation} <- operations do
        header = (operation.responses[unauthorized_status].headers || %{})[header_name]
        {name, header && header.schema}
      end

    expected = for {name, _operation} <- operations, do: {name, expected_schema}

    assert operations != []
    assert actual == expected
  end

  # The spec documents every operation as protected, but only the router's
  # /api scope checks the API token: an operation elsewhere would be
  # documented as protected and served to anyone.
  test "every path in the spec is under /api, the one scope that checks the API token" do
    api_prefix = "/api/"

    paths_outside_api =
      for {path, _item} <- ApiSpec.spec().paths,
          not String.starts_with?(path, api_prefix),
          do: path

    assert paths_outside_api == [],
           "only the /api scope checks the API token, so these paths would be documented as protected but served to anyone: #{inspect(paths_outside_api)}"
  end

  defp operations(spec) do
    for {path, %PathItem{} = item} <- spec.paths,
        {method, %Operation{} = operation} <- Map.from_struct(item) do
      {"#{method} #{path}", operation}
    end
  end

  defp json_schema_ref(%Response{content: %{"application/json" => media_type}}) do
    case media_type.schema do
      %Reference{"$ref": schema_ref} -> schema_ref
      other -> other
    end
  end

  defp json_schema_ref(response), do: response
end
