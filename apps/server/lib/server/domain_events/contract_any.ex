defimpl Server.DomainEvents.Contract, for: Any do
  # The fallback for a domain event with no contract of its own. It raises, with
  # a message saying what to add, so the command that recorded the domain event
  # rolls back. It also lets the server compile while no context implements the
  # protocol yet: without any implementation, the compiler reports every call to
  # it as one that always fails.

  @spec type(term()) :: no_return()
  def type(event), do: raise(ArgumentError, missing(event))

  @spec payload(term()) :: no_return()
  def payload(event), do: raise(ArgumentError, missing(event))

  defp missing(%module{}) do
    "#{inspect(module)} has no Server.DomainEvents.Contract implementation: " <>
      "implement the protocol for it in its context's Infrastructure layer"
  end

  defp missing(event) do
    "#{inspect(event)} is not a domain event struct, so it has no Server.DomainEvents.Contract"
  end
end
