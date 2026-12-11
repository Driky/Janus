defmodule Janus.Client.SetPlaceRequest do
  @moduledoc """
  Provides struct and type for a SetPlaceRequest
  """

  @type t :: %__MODULE__{acting_person_id: String.t(), place: String.t() | nil}

  defstruct [:acting_person_id, :place]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, place: {:union, [:string, :null]}]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id, :place]
  end
end
