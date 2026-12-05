defmodule Bot.Test.Mailbox do
  @moduledoc """
  The test process's mailbox, for the tests that check in which order a
  mock was called: each call sends the test a message.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @doc """
  The first `count` messages already in the test process's mailbox, oldest
  first, with `:nothing` for each one missing.
  """
  @spec received_in_order(non_neg_integer()) :: [term()]
  def received_in_order(count) do
    for _message <- 1..count//1 do
      receive do
        message -> message
      after
        0 -> :nothing
      end
    end
  end
end
