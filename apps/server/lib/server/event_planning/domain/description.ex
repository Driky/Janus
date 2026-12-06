defmodule Server.EventPlanning.Domain.Description do
  @moduledoc """
  What an event is about, as the organizer wrote it, whitespace included:
  at most 4000 characters as people see them (graphemes), Discord's limit
  on a form's paragraph field. It may be empty.
  """

  alias Server.EventPlanning.Domain.DomainError

  @max_length 4000

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  # The messages never repeat the description: they reach logs and API
  # answers.
  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    if String.length(value) > @max_length,
      do: {:error, {:invalid, "a description has at most #{@max_length} characters"}},
      else: {:ok, %__MODULE__{value: value}}
  end

  def new(_value), do: {:error, {:invalid, "a description is a string"}}

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end
end
