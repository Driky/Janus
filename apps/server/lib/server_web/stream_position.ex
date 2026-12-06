defmodule ServerWeb.StreamPosition do
  @moduledoc """
  The one place that turns a `Server.DomainEvents.Position` into the SSE
  event ID of the domain event stream, and reads it back from a
  `Last-Event-ID` header. The ID is the position as
  `Server.DomainEvents.Position.to_string/1` writes it, the form the
  server's log lines name too; parsing it stays here, with the forms a
  client may send.

  The ID is one opaque token, `<transaction_id>-<sequence>`, both in
  decimal digits, such as `742-18`; rows of transaction 0 go out as `0-5`.
  A client sends it back as it got it and never parses it.
  """

  alias Server.DomainEvents.Position

  # The largest transaction ID (a Postgres xid8) and the largest sequence
  # (a Postgres bigint).
  @max_transaction_id 18_446_744_073_709_551_615
  @max_sequence 9_223_372_036_854_775_807

  @doc "The SSE event ID of `position`, as `Position.to_string/1` writes it."
  @spec event_id(Position.t()) :: String.t()
  def event_id(%Position{} = position), do: Position.to_string(position)

  @doc """
  Reads a position back from a `Last-Event-ID` value, or `:error` when the
  value is not one.
  """
  @spec parse(String.t()) :: {:ok, Position.t()} | :error
  def parse(value) do
    # At most as many digits as the largest value has, so a huge header
    # costs no huge integer.
    case Regex.run(~r/\A([0-9]{1,20})(?:-([0-9]{1,19}))?\z/, value, capture: :all_but_first) do
      [transaction_id, sequence] -> position(transaction_id, sequence)
      [sequence] -> legacy(sequence)
      nil -> :error
    end
  end

  @doc """
  The form `parse/1` reads, as a regular expression for the API spec: one
  `<transaction>-<sequence>` token or a bare sequence, with at most as
  many digits as the largest value has. `parse/1` also refuses a value
  past the largest transaction ID or sequence, which no pattern can say.
  """
  @spec pattern() :: String.t()
  def pattern, do: "^[0-9]{1,20}(-[0-9]{1,19})?$"

  @doc """
  What `parse/1` accepts, in words, for the answer to a client whose
  `Last-Event-ID` it refused.
  """
  @spec accepted_forms() :: String.t()
  def accepted_forms do
    "one position the stream sent, <transaction>-<sequence> (a transaction ID of at most " <>
      "#{@max_transaction_id} and a sequence of at most #{@max_sequence}, in decimal digits), " <>
      "or a bare sequence of at most #{@max_sequence} that an earlier server sent"
  end

  defp position(transaction_id, sequence) do
    transaction_id = String.to_integer(transaction_id)
    sequence = String.to_integer(sequence)

    if transaction_id <= @max_transaction_id and sequence <= @max_sequence,
      do: {:ok, %Position{transaction_id: transaction_id, sequence: sequence}},
      else: :error
  end

  # A bare sequence, the event ID an earlier server sent, from a client not
  # yet redeployed. Every row recorded before transaction IDs were stored
  # is in transaction 0, in its old sequence order, and every row recorded
  # since has a higher transaction ID: resuming in transaction 0 skips
  # nothing, and at worst sends again the events recorded since, which the
  # client deduplicates on their envelope ID.
  defp legacy(sequence) do
    sequence = String.to_integer(sequence)

    if sequence <= @max_sequence,
      do: {:ok, %Position{transaction_id: 0, sequence: sequence}},
      else: :error
  end
end
