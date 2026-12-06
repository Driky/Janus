defmodule ServerWeb.ConsumerPositionDatabaseAwayTest do
  # Another process holds the test's sandbox connection, which every
  # process shares here (shared mode, so async: false), so the request's
  # queries wait in the pool's queue until the pool drops them, as when
  # the database is away for a moment.
  use ServerWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Server.DomainEvents.{ConsumerPositions, StreamCrashRow}
  alias Server.Repo

  @wait 5_000

  # Unlike the stream, which serves a position it could not check, since
  # it waits for the database anyway and the next reconnect checks again,
  # a save cannot be checked later: once saved, a position of another
  # database is what the consumer loads after a restart. So it is refused,
  # and the consumer tries again.
  test "answers 503 and saves nothing when the database cannot say whether a position is another database's",
       %{conn: conn} do
    consumer = "bot"
    position = "742-18"
    expected_status = 503

    expected_detail =
      "the server could not check whether position 742-18 is a position of another " <>
        "database, so it saved nothing: try again"

    {conn, log} =
      with_log(fn ->
        release = hold_connection()

        conn =
          conn
          |> put_api_token(:bot)
          |> put_req_header("content-type", "application/json")
          |> put(
            ~p"/api/domain-events/consumers/#{consumer}/position",
            Jason.encode!(%{"position" => position})
          )

        :ok = release.()
        conn
      end)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => expected_detail}}
    OpenApiSpex.TestAssertions.assert_operation_response(conn, "saveConsumerPosition")
    assert ConsumerPositions.fetch(consumer) == :none
    assert log =~ "[warning] " <> expected_detail
  end

  # A crash counted at a position of another database would park, and
  # move the checkpoint to, a position the stream refuses: refused too.
  test "answers 503 to a crash report and counts nothing when the database cannot say whether its position is another database's",
       %{conn: conn} do
    consumer = "bot"
    position = "742-18"
    error = "** (RuntimeError) the stream could not get past it"
    expected_status = 503

    expected_detail =
      "the server could not check whether position 742-18 is a position of another " <>
        "database, so it counted nothing: try again"

    {conn, log} =
      with_log(fn ->
        release = hold_connection()

        conn =
          conn
          |> put_api_token(:bot)
          |> put_req_header("content-type", "application/json")
          |> post(
            ~p"/api/domain-events/consumers/#{consumer}/crashes",
            Jason.encode!(%{"position" => position, "error" => error})
          )

        :ok = release.()
        conn
      end)

    assert json_response(conn, expected_status) == %{"errors" => %{"detail" => expected_detail}}
    OpenApiSpex.TestAssertions.assert_operation_response(conn, "reportStreamCrash")
    assert Repo.get(StreamCrashRow, consumer) == nil
    assert log =~ "[warning] " <> expected_detail
  end

  defp hold_connection do
    test = self()

    holder =
      start_supervised!(
        {Task,
         fn ->
           Repo.checkout(fn ->
             send(test, {:holding, self()})

             receive do
               :release -> :ok
             end
           end)

           send(test, {:released, self()})
         end}
      )

    assert_receive {:holding, ^holder}, @wait

    fn ->
      send(holder, :release)
      assert_receive {:released, ^holder}, @wait
      :ok
    end
  end
end
