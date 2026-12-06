defmodule Server.EventPlanning.Domain.Title do
  @moduledoc """
  An event's title, which becomes the title of its forum post: trimmed of
  the whitespace around it, not blank, at most 100 characters as people
  see them (graphemes), Discord's limit on a thread's name.
  """

  alias Server.EventPlanning.Domain.DomainError

  @max_length 100

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  # The messages never repeat the title: they reach logs and API answers.
  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    trimmed = String.trim(value)

    cond do
      trimmed == "" -> {:error, {:invalid, "a title cannot be only whitespace"}}
      String.length(trimmed) > @max_length -> {:error, {:invalid, too_long()}}
      true -> {:ok, %__MODULE__{value: trimmed}}
    end
  end

  def new(_value), do: {:error, {:invalid, "a title is a string"}}

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t()
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  defp too_long, do: "a title has at most #{@max_length} characters"
end
