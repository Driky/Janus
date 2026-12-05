defimpl Server.DomainEvents.Contract, for: Server.DomainEventsFixture.WireEvent do
  # Classified with the fixture, as a context classifies its implementations
  # with its Infrastructure layer.
  use Boundary, classify_to: Server.DomainEventsFixture

  def type(event), do: event.type

  def payload(event), do: event.payload
end
