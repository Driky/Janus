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

    # The run that resumes looks for what was done from the first claim on,
    # the earliest any of the effect can have been done.
    test "answers resumed, with when the effect was first claimed, to a run claiming it again, as the API spec describes",
         %{conn: conn} do
      event_id = Ecto.UUID.generate()
      claimant = Ecto.UUID.generate()
      first_claimed_at = ~U[2026-12-10 08:00:00.000000Z]
      expected_body = %{"claim" => "resumed", "first_claimed_at" => "2026-12-10T08:00:00.000000Z"}

      %{"claim" => "first"} = conn |> claim(@consumer, event_id, claimant) |> json_response(200)
      set_first_claimed_at!(event_id, first_claimed_at)

      conn = claim(conn, @consumer, event_id, claimant)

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

  describe "POST /api/domain-events/consumers/:consumer/one-time-effects/completions" do
    test "completes the effect, which every later claim then answers completed, and answers 204, as the API spec describes",
         %{conn: conn} do
      event_id = Ecto.UUID.generate()
      first_claimant = Ecto.UUID.generate()
      expected_status = 204

      %{"claim" => "first"} =
        conn |> claim(@consumer, event_id, first_claimant) |> json_response(200)

      completed = complete(conn, @consumer, event_id)
      # The first claimant's own claim would take it again, were it not done.
      claimed_again = claim(conn, @consumer, event_id, first_claimant)

      assert response(completed, expected_status) == ""
      assert_operation_response(completed, "completeOneTimeEffect")
      assert json_response(claimed_again, 200) == %{"claim" => "completed"}
    end

    # A client completes its own effects only, so the web app cannot make
    # the bot skip one.
    test "answers the 403 the API spec describes to the web app acting for the bot, completing nothing",
         %{conn: conn} do
      event_id = Ecto.UUID.generate()
      expected_status = 403

      %{"claim" => "first"} =
        conn |> claim(@consumer, event_id, Ecto.UUID.generate()) |> json_response(200)

      refused = conn |> put_api_token(:web) |> complete(@consumer, event_id)
      # A lease runs, so another claimant is held off, not told completed.
      claimed_again = claim(conn, @consumer, event_id, Ecto.UUID.generate())

      assert json_response(refused, expected_status) == %{"errors" => %{"detail" => "Forbidden"}}
      assert_operation_response(refused, "completeOneTimeEffect")
      assert json_response(claimed_again, 200) == %{"claim" => "held"}
    end

    test "answers the 422 the API spec describes to a body that names no effect of a domain event",
         %{conn: conn} do
      expected_pointers = ["/effect", "/event_version"]

      conn =
        post_json(
          conn,
          ~p"/api/domain-events/consumers/#{@consumer}/one-time-effects/completions",
          %{
            "effect" => "Confirm request",
            "event_id" => Ecto.UUID.generate(),
            "event_version" => 0
          }
        )

      %{"errors" => %{"fields" => fields}} = json_response(conn, 422)
      assert fields |> Enum.map(& &1["pointer"]) |> Enum.sort() == expected_pointers
      assert_operation_response(conn, "completeOneTimeEffect")
    end
  end

  defp set_first_claimed_at!(event_id, first_claimed_at) do
    Server.Repo.query!(
      "UPDATE domain_events.one_time_effects SET first_claimed_at = $3 " <>
        "WHERE consumer = $1 AND event_id = $2::uuid",
      [@consumer, Ecto.UUID.dump!(event_id), first_claimed_at]
    )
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

  defp complete(conn, consumer, event_id),
    do:
      post_json(
        conn,
        ~p"/api/domain-events/consumers/#{consumer}/one-time-effects/completions",
        %{"effect" => @effect, "event_id" => event_id, "event_version" => @event_version}
      )

  defp post_json(conn, path, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end
end
