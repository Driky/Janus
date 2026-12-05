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
