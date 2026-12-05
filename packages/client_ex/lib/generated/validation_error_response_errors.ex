defmodule Janus.Client.ValidationErrorResponseErrors do
  @moduledoc """
  Provides struct and type for a ValidationErrorResponseErrors
  """

  @type t :: %__MODULE__{
          detail: String.t(),
          fields: [Janus.Client.ValidationErrorResponseErrorsFields.t()]
        }

  defstruct [:detail, :fields]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [detail: :string, fields: [{Janus.Client.ValidationErrorResponseErrorsFields, :t}]]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:detail, :fields]
  end
end
