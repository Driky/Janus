defmodule Bot.Discord.Domain.PlaceForm do
  @moduledoc """
  The Set place form, which the setup card's Set place button opens under
  the custom ID `set_place:<event_id>`, tied to the event whose place it
  sets: one field, Place, since the New event forms are at Discord's
  limit of five, so the place is set from a form of its own once the
  event is drafted.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm

  # Never renamed: a form a member has open carries it, and Discord hands
  # it back with the submission (see the README's "Buttons"). A form's
  # actions are routed apart from a button's, so it shares the name of the
  # button that opens it.
  @action "set_place"

  # Discord's limit on an embed field's value, where the place is shown,
  # and the server's bound on a place.
  @max_length 1024

  @doc """
  The form that sets the place of the event `event_id`. Its field is not
  prefilled: the setup card it opens from shows the place.
  """
  @spec form(String.t()) :: DraftEventForm.t()
  def form(event_id) do
    {:ok, form_id} = ButtonId.new(@action, event_id)

    %{
      form_id: form_id,
      title: "Set place",
      fields: [
        %{
          id: "place",
          label: "Place",
          style: :short,
          required?: false,
          min_length: 0,
          max_length: @max_length,
          placeholder: "Where it takes place. Leave it empty to clear the place.",
          value: nil
        }
      ]
    }
  end

  @doc """
  The place a submitted form asks for, from its fields by their IDs: as
  typed, which the server trims, a blank one clearing the place, or nil,
  no place, for a field Discord handed back empty or left out.
  """
  @spec read(%{String.t() => String.t()}) :: String.t() | nil
  def read(submitted) do
    case Map.get(submitted, "place", "") do
      "" -> nil
      place -> place
    end
  end
end
