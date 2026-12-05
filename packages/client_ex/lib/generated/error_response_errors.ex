defmodule Janus.Client.ErrorResponseErrors do
  @moduledoc """
  Provides struct and type for a ErrorResponseErrors
  """

  @type t :: %__MODULE__{detail: String.t()}

  defstruct [:detail]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [detail: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:detail]
  end
end
