defmodule Janus.Client.ValidationErrorResponseErrorsFields do
  @moduledoc """
  Provides struct and type for a ValidationErrorResponseErrorsFields
  """

  @type t :: %__MODULE__{message: String.t(), pointer: String.t()}

  defstruct [:message, :pointer]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [message: :string, pointer: :string]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:message, :pointer]
  end
end
