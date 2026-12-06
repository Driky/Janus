defmodule Janus.Client.ReportStreamCrashRequest do
  @moduledoc """
  Provides struct and type for a ReportStreamCrashRequest
  """

  @type t :: %__MODULE__{error: String.t(), position: String.t()}

  defstruct [:error, :position]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [error: :string, position: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:error, :position]
  end
end
