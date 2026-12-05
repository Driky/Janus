defmodule Server.DomainEventsFixture.NoteWritten do
  @moduledoc "The fixture command's domain event: a note was written."

  @enforce_keys [:notebook, :note_id, :body]
  defstruct @enforce_keys

  @type t :: %__MODULE__{notebook: String.t(), note_id: pos_integer(), body: String.t()}

  @spec new(String.t(), pos_integer(), String.t()) :: t()
  def new(notebook, note_id, body),
    do: %__MODULE__{notebook: notebook, note_id: note_id, body: body}
end
