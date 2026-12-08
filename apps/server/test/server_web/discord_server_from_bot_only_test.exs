defmodule ServerWeb.DiscordServerFromBotOnlyTest do
  use ServerWeb.ConnCase, async: true

  alias OpenApiSpex.{MediaType, Operation, PathItem, Reference, RequestBody, Schema}
  alias ServerWeb.ApiSpec

  # Only the bot reads Discord interactions, and Server.Identity trusts the
  # Discord server and admin rights a request states, so every operation
  # whose request carries a Discord server (`server`) must refuse it from
  # any other client. ServerWeb.RequireBotForDiscordServer does it, in each
  # controller that plugs it. This state arises when an operation gains a
  # `server` field in a controller that does not run the plug for it: the
  # spec then accepts the field from any client, and nothing else fails.
  test "every operation whose request carries a Discord server refuses one from a client other than the bot, with 403" do
    server = %{"discord_server_id" => "1100000000000000001", "administrator" => true}
    path_parameter_value = "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
    forbidden_status = 403
    spec = ApiSpec.spec()

    operations = operations_carrying_a_discord_server(spec)

    actual =
      for {method, path, operation_id} <- operations do
        conn =
          build_conn()
          |> put_api_token(:web)
          |> put_req_header("content-type", "application/json")
          |> dispatch(
            @endpoint,
            method,
            String.replace(path, ~r/\{[^}]+\}/, path_parameter_value),
            Jason.encode!(%{"server" => server})
          )

        {operation_id, conn.status}
      end

    expected =
      for {_method, _path, operation_id} <- operations, do: {operation_id, forbidden_status}

    assert operations != []
    assert actual == expected
  end

  defp operations_carrying_a_discord_server(spec) do
    for {path, %PathItem{} = item} <- spec.paths,
        {method, %Operation{requestBody: %RequestBody{} = request_body} = operation} <-
          Map.from_struct(item),
        carries_a_discord_server?(spec, request_body) do
      {method, path, operation.operationId}
    end
  end

  defp carries_a_discord_server?(spec, %RequestBody{content: %{"application/json" => media_type}}) do
    %MediaType{schema: %Reference{"$ref": "#/components/schemas/" <> title}} = media_type
    %Schema{properties: properties} = Map.fetch!(spec.components.schemas, title)

    Map.has_key?(properties || %{}, :server)
  end

  defp carries_a_discord_server?(_spec, %RequestBody{}), do: false
end
