defmodule Janus.Client.ClaimOneTimeEffectResponse do
  @moduledoc """
  Provides struct and type for a ClaimOneTimeEffectResponse
  """

  @type t :: %__MODULE__{claim: String.t()}

  defstruct [:claim]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [claim: {:enum, ["first", "resumed", "held", "completed"]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:claim]
  end
end
