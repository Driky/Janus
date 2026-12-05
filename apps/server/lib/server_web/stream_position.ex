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

  # The largest sequence: the outbox's sequence is a Postgres bigint.
  @max_sequence 9_223_372_036_854_775_807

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
        legacy(value)
    end
  end

  # A bare sequence, the event ID an earlier server sent, from a client not
  # yet redeployed. Every row recorded before transaction IDs were stored
  # is in transaction 0, in its old sequence order, and every row recorded
  # since has a higher transaction ID: resuming in transaction 0 skips
  # nothing, and at worst sends again the events recorded since, which the
  # client deduplicates on their envelope ID.
  defp legacy(value) do
    if value =~ ~r/\A[0-9]+\z/ and String.to_integer(value) <= @max_sequence,
      do: {:ok, %Position{transaction_id: 0, sequence: String.to_integer(value)}},
      else: :error
  end
end
