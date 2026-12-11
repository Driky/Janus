defmodule Server.Application.DomainEventHandlersTest do
  use ExUnit.Case, async: true

  alias Server.Application.DomainEventHandlers
  alias Server.EventPlanning.Infrastructure.ArchiveWhenTookPlace

  # Archiving must survive a crash between the commit of EventTookPlace and
  # its dispatch, or an event would stay Took place for ever: it reads the
  # outbox, durable, rather than ride the best effort bus.
  test "runs the archiving policy as a durable consumer of the outbox" do
    expected = [{"server:archive_when_took_place", :durable, ArchiveWhenTookPlace}]

    assert DomainEventHandlers.durable_consumers() == expected
  end

  # A checkpoint, crash record and parked stream messages are kept per
  # consumer name, and an API client moves its own: a consumer that runs in
  # the server must never share its name with one.
  test "names every durable consumer that runs in the server apart from every API client" do
    api_clients =
      for {client, _token} <- Application.fetch_env!(:janus_server, :api_tokens),
          do: Atom.to_string(client)

    names = for {name, :durable, _handler} <- DomainEventHandlers.durable_consumers(), do: name

    assert {names != [], Enum.filter(names, &(&1 in api_clients))} == {true, []}
  end
end
