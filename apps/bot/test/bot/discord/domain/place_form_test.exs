defmodule Bot.Discord.Domain.PlaceFormTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.PlaceForm

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # One field, since the New event forms are at Discord's five. It is not
  # prefilled, the place being on the setup card it opens from, and left
  # empty it clears the place, which its example says. Its bound is the
  # 1024 characters Discord shows in an embed's field. The custom ID ties
  # the form to the event, and the router routes its action: this pins it.
  test "is the form set_place:<event_id>, with one optional short field, Place, of up to 1024 characters" do
    {:ok, expected_form_id} = ButtonId.new("set_place", @event_id)

    expected_form = %{
      form_id: expected_form_id,
      title: "Set place",
      fields: [
        %{
          id: "place",
          label: "Place",
          style: :short,
          required?: false,
          min_length: 0,
          max_length: 1024,
          placeholder: "Where it takes place. Leave it empty to clear the place.",
          value: nil
        }
      ]
    }

    assert PlaceForm.form(@event_id) == expected_form
  end

  # The server trims what is typed and takes a blank place as none, so the
  # bot sends a typed place as it is. Discord hands an empty field back
  # empty or leaves it out, and the API takes null for no place.
  for {label, submitted, expected} <- [
        {"a typed place as it is", %{"place" => " The boathouse "}, " The boathouse "},
        {"an empty field as no place", %{"place" => ""}, nil},
        {"a field left out as no place", %{}, nil}
      ] do
    test "reads #{label}" do
      assert PlaceForm.read(unquote(Macro.escape(submitted))) == unquote(expected)
    end
  end

  # Each says why, privately, and what may fix it; none repeats the place
  # the member typed.
  for {reason, expected} <- [
        {:not_found, "Could not set the place: this event is no longer available to you."},
        {:not_an_organizer, "Could not set the place: only the event's organizers can set it."},
        {:already_took_place,
         "Could not set the place: the event already took place, and only an event that has " <>
           "not can have its place set."},
        {:already_cancelled, "Could not set the place: the event is cancelled."},
        {:place_too_long,
         "Could not set the place: it is too long. Shorten it to at most 1024 characters, " <>
           "then click Set place again."},
        {:unavailable,
         "Could not set the place: the server could not be reached or failed. " <>
           "Try again in a moment."},
        {:rejected,
         "Could not set the place: the server refused. Ask whoever runs the bot, " <>
           "whose log says why."},
        {:crashed,
         "Could not set the place: something went wrong in the bot. Try again, and if " <>
           "it happens again, ask whoever runs the bot."}
      ] do
    test "says why the place was not set: #{reason}" do
      assert PlaceForm.failure(unquote(reason)) == unquote(expected)
    end
  end
end
