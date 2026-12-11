defmodule Janus.Client.CancelEventRequest do
  @moduledoc """
  Provides struct and type for a CancelEventRequest
  """

  @type t :: %__MODULE__{acting_person_id: String.t(), only_while_draft: boolean | nil}

  defstruct [:acting_person_id, :only_while_draft]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [acting_person_id: {:string, "uuid"}, only_while_draft: :boolean]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [:acting_person_id]
  end
end
