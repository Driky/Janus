defmodule ServerWeb.DatePollFixture do
  @moduledoc """
  What the tests of the date poll's operations arrange over the API, as
  the clients do: Persons, a call for interest, published, and a date poll
  open on it. `conn` carries the API token of the client that asks
  (`ServerWeb.ConnCase.put_api_token/2`).
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  use ServerWeb, :verified_routes

  import Phoenix.ConnTest
  import Plug.Conn
  import Server.SnowflakeFixture

  @endpoint ServerWeb.Endpoint

  # Two evenings by the lake in Paris (summer time, two hours ahead of
  # UTC), voted on until the Wednesday before.
  @poll %{
    "options" => [
      %{"starts_at_local" => "2099-06-13T18:00"},
      %{"starts_at_local" => "2099-06-14T18:00"}
    ],
    "duration_minutes" => 180,
    "time_zone" => "Europe/Paris",
    "deadline_at_local" => "2099-06-10T18:00",
    "bump_every_day" => false
  }

  @doc """
  The poll `open!/4` and `picking!/3` open, as an organizer states it, with
  no acting Person: Saturday and Sunday, June 13 and 14, 2099, at 18:00 in
  Paris for 180 minutes, its deadline on the Wednesday before at 18:00.
  """
  def stated_poll, do: @poll

  @doc """
  A setup step: gives the test a `discord_server_id` in whose Discord
  server a Discord server admin set a forum channel with /setup, which
  drafting asks for. The ID is fresh, so no other test writes its server
  settings.
  """
  def set_forum_channel(_context) do
    discord_server_id = unique_snowflake()

    {:ok, _settings} =
      Server.DiscordIntegration.set_forum_channel(%{
        discord_server_id: discord_server_id,
        forum_channel_id: "1578694137836732426"
      })

    {:ok, discord_server_id: discord_server_id}
  end

  @doc "PUTs `request` to `path` as the clients send it: a JSON body, said to be one."
  def put_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> put(path, Jason.encode!(request))
  end

  @doc "POSTs `request` to `path`, as `put_json/3` PUTs it."
  def post_json(conn, path, request) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(request))
  end

  @doc "Registers a Person, and answers their PersonId."
  def register_person! do
    {:ok, %{person: person}} =
      Server.Identity.resolve_discord_person(%{
        discord_user_id: unique_snowflake(),
        display_name: "Ada"
      })

    person.id.value
  end

  @doc """
  A draft in `mode` by a newly registered Person in the Discord server, as
  the API answers it, its date June 12, 2099, at 18:00 in Paris.
  """
  def draft!(conn, discord_server_id, mode \\ "call_for_interest") do
    request = %{
      "acting_person_id" => register_person!(),
      "server" => %{"discord_server_id" => discord_server_id, "administrator" => false},
      "title" => "Picnic by the lake",
      "description" => "Bring something to share.",
      "mode" => mode,
      "schedule" => %{
        "starts_at_local" => "2099-06-12T18:00",
        "time_zone" => "Europe/Paris",
        "duration_minutes" => 180
      },
      "idempotency_key" => "discord-interaction:" <> unique_snowflake()
    }

    conn
    |> post_json(~p"/api/events", request)
    |> json_response(201)
  end

  @doc """
  A call for interest by a newly registered Person in the Discord server,
  with a tentative date, published: it gauges interest. As the API answers
  it.
  """
  def publish_call_for_interest!(conn, discord_server_id) do
    drafted = draft!(conn, discord_server_id)
    [organizer_id] = drafted["organizer_ids"]

    conn
    |> post_json(
      ~p"/api/events/#{drafted["event_id"]}/publish",
      %{"acting_person_id" => organizer_id}
    )
    |> json_response(200)
  end

  @doc "Opens `poll` on the event for its organizer, and answers it as the API does."
  def open!(conn, event_id, organizer_id, poll \\ @poll) do
    conn
    |> post_json(
      ~p"/api/events/#{event_id}/date-polls",
      Map.put(poll, "acting_person_id", organizer_id)
    )
    |> json_response(201)
  end

  @doc """
  A published call for interest with `poll` open on it: the event, its
  organizer, the poll as the API answered it, its ID and those of its date
  options, earliest start first.
  """
  def picking!(conn, discord_server_id, poll \\ @poll) do
    published = publish_call_for_interest!(conn, discord_server_id)
    [organizer_id] = published["organizer_ids"]
    event_id = published["event_id"]
    opened = open!(conn, event_id, organizer_id, poll)

    %{
      event_id: event_id,
      organizer_id: organizer_id,
      poll: opened,
      poll_id: opened["id"],
      options: Enum.map(opened["options"], & &1["id"])
    }
  end

  @doc "Clicks Interested on the event for `person_id`, a new Person by default, and answers them."
  def interested!(conn, event_id, person_id \\ register_person!()) do
    conn
    |> post_json(~p"/api/events/#{event_id}/declare-interest", %{"acting_person_id" => person_id})
    |> json_response(200)

    person_id
  end
end
