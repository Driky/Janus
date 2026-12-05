defmodule Janus.Client.TestGuest do
  @moduledoc false
  # Stands in for a generated schema module, in the shape oapi_generator
  # writes.

  @type t :: %__MODULE__{name: String.t()}

  defstruct [:name]

  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [name: :string]
  end
end
