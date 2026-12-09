defmodule Server.DomainEventsFixture.NoteWithUnencodablePayload do
  @moduledoc "A fixture domain event whose contract gives a payload that JSON cannot encode."

  @enforce_keys [:notebook, :note_id]
  defstruct @enforce_keys

  @type t :: %__MODULE__{notebook: String.t(), note_id: pos_integer()}

  @spec new(String.t(), pos_integer()) :: t()
  def new(notebook, note_id), do: %__MODULE__{notebook: notebook, note_id: note_id}
end
