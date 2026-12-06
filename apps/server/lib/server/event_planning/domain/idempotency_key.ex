defmodule Server.EventPlanning.Domain.IdempotencyKey do
  @moduledoc """
  The key a client gives a draft it means to make, unique among the drafts
  of the acting Person, so a request it retries drafts once: 1 to 100
  characters, opaque to the server, kept as sent. The bot sends
  `discord-interaction:` and the ID of the form submission.
  """

  alias Server.EventPlanning.Domain.DomainError

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @max_length 100

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    if String.length(value) in 1..@max_length//1,
      do: {:ok, %__MODULE__{value: value}},
      else: invalid()
  end

  def new(_value), do: invalid()

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  defp invalid,
    do: {:error, {:invalid, "an idempotency key has 1 to #{@max_length} characters"}}
end
