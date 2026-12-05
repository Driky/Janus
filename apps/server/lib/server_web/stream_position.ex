defmodule ServerWeb.StreamPosition do
  @moduledoc """
  The one place that writes a `Server.DomainEvents.Position` as the SSE
  event ID of the domain event stream, and reads it back from a
  `Last-Event-ID` header.

  The ID is one opaque token, `<transaction_id>-<sequence>`, both in
  decimal digits, such as `742-18`; rows of transaction 0 go out as `0-5`.
  A client sends it back as it got it and never parses it.
  """

  alias Server.DomainEvents.Position

  @doc "The SSE event ID of `position`."
  @spec event_id(Position.t()) :: String.t()
  def event_id(%Position{transaction_id: transaction_id, sequence: sequence}),
    do: "#{transaction_id}-#{sequence}"

  @doc """
  Reads a position back from a `Last-Event-ID` value, or `:error` when the
  value is not one.
  """
  @spec parse(String.t()) :: {:ok, Position.t()} | :error
  def parse(value) do
    case Regex.run(~r/\A([0-9]+)-([0-9]+)\z/, value, capture: :all_but_first) do
      [transaction_id, sequence] ->
        {:ok,
         %Position{
           transaction_id: String.to_integer(transaction_id),
           sequence: String.to_integer(sequence)
         }}

      nil ->
        :error
    end
  end
end
