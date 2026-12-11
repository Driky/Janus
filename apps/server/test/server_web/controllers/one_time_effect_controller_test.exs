defmodule ServerWeb.OneTimeEffectControllerTest do
  # Not async: the API takes a client's own consumer only, so these tests
  # claim the bot's one-time effects under the consumer "bot", a key no
  # test can make its own (see StreamCrashControllerTest). Each claims an
  # effect of an Event of its own.
  use ServerWeb.ConnCase, async: false

  import OpenApiSpex.TestAssertions

  @consumer "bot"
  @effect "confirm_request"
  @event_version 7
  @lease_seconds 25

  setup %{conn: conn}, do: {:ok, conn: put_api_token(conn, :bot)}

  describe "POST /api/domain-events/consumers/:consumer/one-time-effects/claims" do
    test "answers first to the claim of an effect no run claimed yet, as the API spec describes",
         %{conn: conn} do
      event_id = Ecto.UUID.generate()
      expected_body = %{"claim" => "first"}

      conn = claim(conn, @consumer, event_id, Ecto.UUID.generate())

      assert json_response(conn, 200) == expected_body
      assert_operation_response(conn, "claimOneTimeEffect")
    end

    # The same rule as every consumer operation: a client claims its own
    # effects only, so the web app cannot hold off the bot's.
    test "answers the 403 the API spec describes to the web app acting for the bot, claiming nothing",
         %{conn: conn} do
      event_id = Ecto.UUID.generate()
      expected_status = 403

      refused = conn |> put_api_token(:web) |> claim(@consumer, event_id, Ecto.UUID.generate())
      claimed = claim(conn, @consumer, event_id, Ecto.UUID.generate())

      assert json_response(refused, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
      assert_operation_response(refused, "claimOneTimeEffect")
      assert json_response(claimed, 200) == %{"claim" => "first"}
    end

    test "answers the 422 the API spec describes to a body that is not a claim, naming each field",
         %{conn: conn} do
      expected_pointers = ["/event_id", "/event_version", "/lease_seconds"]

      conn =
        post_json(conn, ~p"/api/domain-events/consumers/#{@consumer}/one-time-effects/claims", %{
          "effect" => @effect,
          "event_id" => "picnic",
          "event_version" => 0,
          "claimant" => Ecto.UUID.generate(),
          "lease_seconds" => 0
        })

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert fields |> Enum.map(& &1["pointer"]) |> Enum.sort() == expected_pointers
      assert_operation_response(conn, "claimOneTimeEffect")
    end
  end

  defp claim(conn, consumer, event_id, claimant),
    do:
      post_json(conn, ~p"/api/domain-events/consumers/#{consumer}/one-time-effects/claims", %{
        "effect" => @effect,
        "event_id" => event_id,
        "event_version" => @event_version,
        "claimant" => claimant,
        "lease_seconds" => @lease_seconds
      })

  defp post_json(conn, path, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end
end
