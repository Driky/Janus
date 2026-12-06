defmodule Server.DomainEvents.Position do
  @moduledoc """
  A position in the outbox, as a reader of it (the SSE stream) keeps it:
  the `transaction_id` and `sequence` of the last row it handled. The
  outbox is read in `(transaction_id, sequence)` order, so a reader
  resumes with the rows past its position (see
  `Server.DomainEvents.Feed`).

  `start/0`, transaction 0 and sequence 0, comes before every row: rows
  recorded before transaction IDs were stored, and rows restored from
  another database, are in transaction 0, with sequences from 1.
  """

  # The largest transaction ID (a Postgres xid8) and the largest sequence
  # (a Postgres bigint).
  @max_transaction_id 18_446_744_073_709_551_615
  @max_sequence 9_223_372_036_854_775_807

  @enforce_keys [:transaction_id, :sequence]
  defstruct @enforce_keys

  @type t :: %__MODULE__{transaction_id: non_neg_integer(), sequence: non_neg_integer()}

  @doc "The position before every row of the outbox."
  @spec start() :: %__MODULE__{transaction_id: 0, sequence: 0}
  def start, do: %__MODULE__{transaction_id: 0, sequence: 0}

  @doc """
  The position of a row, from anything that carries its `transaction_id`
  and `sequence`, such as a `Server.DomainEvents.StoredEvent`.
  """
  @spec of(%{
          :transaction_id => non_neg_integer(),
          :sequence => non_neg_integer(),
          optional(atom()) => term()
        }) :: t()
  def of(%{transaction_id: transaction_id, sequence: sequence}),
    do: %__MODULE__{transaction_id: transaction_id, sequence: sequence}

  @doc """
  The position written out, `<transaction_id>-<sequence>` in decimal
  digits, such as `742-18`: the SSE event ID the stream sends
  (`ServerWeb.StreamPosition`), and the position the server's and the
  bot's log lines name, so a line of one can be matched to the other's.
  """
  @spec to_string(t()) :: String.t()
  def to_string(%__MODULE__{transaction_id: transaction_id, sequence: sequence}),
    do: "#{transaction_id}-#{sequence}"

  @doc """
  Reads back a position `to_string/1` wrote, `<transaction_id>-<sequence>`,
  or `:error` when the text is not one: other characters, or a transaction
  ID or sequence past the largest one (a Postgres xid8 and bigint). The one
  place that reads the form `to_string/1` writes: the stream's
  `Last-Event-ID` (which also takes the bare sequence an earlier server
  sent) and the position a Janus admin copies from a log line both go
  through it.
  """
  @spec parse(String.t()) :: {:ok, t()} | :error
  def parse(text) when is_binary(text) do
    # At most as many digits as the largest value has, so a huge text
    # costs no huge integer.
    case Regex.run(~r/\A([0-9]{1,20})-([0-9]{1,19})\z/, text, capture: :all_but_first) do
      [transaction_id, sequence] ->
        bounded(String.to_integer(transaction_id), String.to_integer(sequence))

      nil ->
        :error
    end
  end

  defp bounded(transaction_id, sequence)
       when transaction_id <= @max_transaction_id and sequence <= @max_sequence,
       do: {:ok, %__MODULE__{transaction_id: transaction_id, sequence: sequence}}

  defp bounded(_transaction_id, _sequence), do: :error

  @doc "Compares two positions in the order the outbox is read in."
  @spec compare(t(), t()) :: :lt | :eq | :gt
  def compare(%__MODULE__{} = left, %__MODULE__{} = right) do
    left_key = {left.transaction_id, left.sequence}
    right_key = {right.transaction_id, right.sequence}

    cond do
      left_key < right_key -> :lt
      left_key > right_key -> :gt
      true -> :eq
    end
  end
end
