defmodule Server.EventPlanning.Domain.Place do
  @moduledoc """
  Where an event takes place, as its organizers write it: trimmed of the
  whitespace around it, at most 1024 characters as people see them
  (graphemes), Discord's limit on an embed field's value, where the place
  is shown. Text that is empty or only whitespace once trimmed is no
  place: `new/1` answers nil for it, so setting it clears the place. A
  place holds no U+0000 character, which Postgres text cannot store.
  """

  alias Server.EventPlanning.Domain.DomainError

  @max_length 1024

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @doc """
  The place `value` stands for, or nil when it is blank, no place. A
  place over the bound, one holding U+0000, which Postgres text cannot
  store, or anything that is not a string, is refused.
  """
  # The messages never repeat the place: they reach logs and API answers.
  @spec new(term()) :: {:ok, t() | nil} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) do
    trimmed = String.trim(value)

    cond do
      trimmed == "" ->
        {:ok, nil}

      String.contains?(trimmed, <<0>>) ->
        {:error, {:invalid, "a place holds no U+0000 character"}}

      String.length(trimmed) > @max_length ->
        {:error, {:invalid, too_long()}}

      true ->
        {:ok, %__MODULE__{value: trimmed}}
    end
  end

  def new(_value), do: {:error, {:invalid, "a place is a string"}}

  @doc "Like `new/1`, for trusted input: raises `DomainError` when the value breaks the rule."
  @spec new!(String.t()) :: t() | nil
  def new!(value) do
    case new(value) do
      {:ok, valid} -> valid
      {:error, reason} -> raise DomainError, reason
    end
  end

  defp too_long, do: "a place has at most #{@max_length} characters"
end
