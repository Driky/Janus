defmodule Server.EventPlanning.Domain.IdempotencyKey do
  @moduledoc """
  The key a client gives a draft it means to make, unique among the drafts
  of the acting Person, so a request it retries drafts once: 1 to 100
  characters, opaque to the server, kept as sent. The bot sends
  `discord-interaction:` and the ID of the form submission.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(String.t()) :: {:ok, t()}
  def new(value), do: {:ok, %__MODULE__{value: value}}
end
