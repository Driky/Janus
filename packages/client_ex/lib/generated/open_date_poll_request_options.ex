defmodule Janus.Client.OpenDatePollRequestOptions do
  @moduledoc """
  Provides struct and type for a OpenDatePollRequestOptions
  """

  @type t :: %__MODULE__{starts_at_local: String.t()}

  defstruct [:starts_at_local]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [starts_at_local: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:starts_at_local]
  end
end
