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
end
