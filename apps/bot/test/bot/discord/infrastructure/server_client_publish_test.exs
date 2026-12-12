defmodule Bot.Discord.Infrastructure.ServerClientPublishTest do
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

  # An event as the server answers it once published, in its forum, with
  # its post recorded or not.
  defp event_body(post_id) do
    JSON.encode!(%{
      "event_id" => @event_id,
      "discord_server_id" => "1100000000000000001",
      "status" => "scheduled",
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => "call_for_interest",
      "schedule" => nil,
      "forum_post" => %{"forum_channel_id" => "1578694137836732426", "post_id" => post_id},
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
  end

  setup do
    bypass = Bypass.open()
    Application.put_env(:bot, :server_base_url, "http://localhost:#{bypass.port}")
    on_exit(fn -> Application.delete_env(:bot, :server_base_url) end)
    {:ok, bypass: bypass, base_url: "http://localhost:#{bypass.port}"}
  end

  describe "publish_event" do
    # Only the event's organizers publish it, whatever their role in its
    # Discord server, so the member's Discord server and admin rights do
    # not go with it, even for a Discord server admin.
    test "posts the acting Person, with no Discord server, and returns the event published",
         %{bypass: bypass} do
      expected_body = %{"acting_person_id" => @person_id}

      test_process = self()

      Bypass.expect_once(bypass, "POST", "/api/events/#{@event_id}/publish", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, event_body(nil))
      end)

      {:ok, event} = ServerClient.publish_event(@event_id, publish_request(), @answer_timeout_ms)

      assert_received {:sent, ^expected_body}
      assert {event.event_id, event.status} == {@event_id, "scheduled"}
    end
  end

  describe "publish_event gives a coarse reason and logs why the server did not publish" do
    for {label, status, body, expected_reason} <- [
          {"no event the Person may see", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"an event that is not a draft", 409,
           ~s({"errors":{"detail":"The event is not a draft.","reason":"not_a_draft"}}),
           :not_a_draft},
          {"a draft whose start has passed", 409,
           ~s({"errors":{"detail":"The start has passed.","reason":"start_passed"}}),
           :start_passed},
          {"a Discord server with no forum channel", 409,
           ~s({"errors":{"detail":"No forum channel.","reason":"no_forum_channel"}}),
           :no_forum_channel},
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
          "[warning] Publishing event #{@event_id} for Person #{@person_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "POST",
          "/api/events/#{@event_id}/publish",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.publish_event(@event_id, publish_request(), @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end

    test "when the server cannot be reached", %{bypass: bypass} do
      Bypass.down(bypass)

      {result, _log} =
        with_log(fn ->
          ServerClient.publish_event(@event_id, publish_request(), @answer_timeout_ms)
        end)

      assert result == {:error, :unavailable}
    end
  end

  describe "record_forum_post" do
    test "puts the post the bot created and returns the event with it", %{bypass: bypass} do
      post_id = "1578694137836732500"
      expected_body = %{"post_id" => post_id}
      test_process = self()

      Bypass.expect_once(bypass, "PUT", "/api/events/#{@event_id}/forum-post", fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test_process, {:sent, JSON.decode!(body)})
        respond(conn, 200, event_body(post_id))
      end)

      {:ok, event} = ServerClient.record_forum_post(@event_id, post_id, @answer_timeout_ms)

      assert_received {:sent, ^expected_body}
      assert event.forum_post.post_id == post_id
    end
  end

  describe "record_forum_post gives a coarse reason and logs why the server did not record it" do
    # A 409 is another post recorded already, or an event still a draft:
    # the bot reads the event again to learn which. Another post recorded
    # first is how DrawEventPost settles two runs at once, so it is no
    # failure to warn of.
    test "when the server answers a conflict, logged as information", %{
      bypass: bypass,
      base_url: base_url
    } do
      post_id = "1578694137836732500"
      conflict_body = ~s({"errors":{"detail":"Conflict"}})

      expected_line =
        "[info] Recording forum post #{post_id} of event #{@event_id} at #{base_url} failed: "

      Bypass.expect_once(
        bypass,
        "PUT",
        "/api/events/#{@event_id}/forum-post",
        &respond(&1, 409, conflict_body)
      )

      {result, log} =
        with_log(fn -> ServerClient.record_forum_post(@event_id, post_id, @answer_timeout_ms) end)

      assert {result, log =~ expected_line} == {{:error, :conflict}, true}
    end

    for {label, status, body, expected_reason} <- [
          {"no event", 404, ~s({"errors":{"detail":"Not Found"}}), :not_found},
          {"a failure on the server's side", 502, ~s({"errors":{}}), :unavailable},
          {"a refusal of the bot's request", 422, ~s({"errors":{"detail":"x"}}), :rejected}
        ] do
      test "when the server answers #{label}", %{bypass: bypass, base_url: base_url} do
        post_id = "1578694137836732500"
        expected_reason = unquote(expected_reason)

        expected_line =
          "[warning] Recording forum post #{post_id} of event #{@event_id} at #{base_url} failed: "

        Bypass.expect_once(
          bypass,
          "PUT",
          "/api/events/#{@event_id}/forum-post",
          &respond(&1, unquote(status), unquote(body))
        )

        {result, log} =
          with_log(fn ->
            ServerClient.record_forum_post(@event_id, post_id, @answer_timeout_ms)
          end)

        assert {result, log =~ expected_line} == {{:error, expected_reason}, true}
      end
    end
  end

  defp publish_request, do: %{person_id: @person_id}

  defp respond(conn, status, body) do
    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.resp(status, body)
  end
end
