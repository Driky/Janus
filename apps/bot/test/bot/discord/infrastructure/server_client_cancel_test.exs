defmodule Bot.Discord.Infrastructure.ServerClientCancelTest do
  # Not async: the tests set the server's base URL in the application
  # environment, which the client reads.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Bot.Discord.Infrastructure.ServerClient

  # The time budget of a call the local server answers: long enough for it
  # to answer even on a loaded machine, as under the parallel gate, so only
  # a server that never answers reaches a timeout. It costs nothing while
  # the server answers.
  @answer_timeout_ms 30_000

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"

  # An event as the server answers it once cancelled, in its forum.
  @cancelled_body JSON.encode!(%{
                    "event_id" => @event_id,
                    "discord_server_id" => "1100000000000000001",
                    "status" => "cancelled",
                    "title" => "Picnic by the lake",
                    "description" => "Bring something to share.",
                    "mode" => "call_for_interest",
                    "schedule" => nil,
                    "forum_post" => %{
                      "forum_channel_id" => "1578694137836732426",
                      "post_id" => "1578694137836732500"
                    },
                    "organizer_ids" => [@person_id],
                    "organizers" => [
                      %{
                        "person_id" => @person_id,
                        "display_name" => "Ada",
                        "discord_user_id" => "80351110224678912"
                      }
                    ],
                    "participation_counts" => %{"interested" => 0, "going" => 0, "declined" => 0},
                    "frozen" => false
                  })

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "cancel_event" do
    # Only the event's organizers cancel it, whatever their role in its
    # Discord server, so the member's Discord server and admin rights do
    # not go with it.
    test "posts the acting Person, with no Discord server, and returns the event cancelled",
         %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id}
      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/cancel", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, @cancelled_body)
      end)

      {:ok, event} =
        ServerClient.cancel_event(@event_id, %{person_id: @person_id}, @answer_timeout_ms)

      assert_received {:sent, ^expected_body}
      assert {event.event_id, event.status} == {@event_id, "cancelled"}
    end
  end

  describe "cancel_event given only while a draft" do
    # The confirmation drawn for a draft cancels it only while it is one,
    # so the server refuses it once the event was published since.
    test "posts only_while_draft with the acting Person", %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id, "only_while_draft" => true}
      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/cancel", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, @cancelled_body)
      end)

      {:ok, _event} =
        ServerClient.cancel_event(
          @event_id,
          %{person_id: @person_id, only_while_draft: true},
          @answer_timeout_ms
        )

      assert_received {:sent, ^expected_body}
    end
  end

  describe "cancel_event gives a coarse reason and logs why the server did not cancel" do
    for {label, status, body, expected_reason} <- [
          {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"a Person who does not organize the event", 403,
           ~s({"errors":{"detail":"Only the event's organizers may cancel it."}}),
           :not_an_organizer},
          {"an event that already took place", 409,
           ~s({"errors":{"detail":"It took place.","reason":"already_took_place"}}),
           :already_took_place},
          {"an event published since a cancel given only while a draft", 409,
           ~s({"errors":{"detail":"Published since.","reason":"no_longer_a_draft"}}),
           :no_longer_a_draft},
          {"a failure on the server's side", 503, ~s({"errors":{}}), :unavailable},
          {"a limit on the bot's rate", 429, ~s({"errors":{}}), :unavailable},
          {"a refused API token", 401, ~s({"errors":{"detail":"Unauthorized"}}), :rejected},
          {"a conflict it does not describe", 409, ~s({"errors":{"detail":"Conflict"}}),
           :rejected},
          # A reason a newer server adds is outside the enum the client
          # decodes, so the body is kept raw, as for any refusal.
          {"a conflict reason it does not know", 409,
           ~s({"errors":{"detail":"Archived.","reason":"archived"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Cancelling event #{@event_id} for Person #{@person_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "POST",
          "/api/events/#{@event_id}/cancel",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.cancel_event(@event_id, %{person_id: @person_id}, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    test "when the server cannot be reached", %{bypass: bypass} do
      Bypass.down(bypass)

      {result, _log} =
        with_log(fn ->
          ServerClient.cancel_event(@event_id, %{person_id: @person_id}, @answer_timeout_ms)
        end)

      assert result == {:error, :unavailable}
    end
  end

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
