defmodule Bot.Discord.Domain.DraftEventFormTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.DraftEventForm

  # Members type the start with a space, as people write it, or with the T
  # of ISO 8601; the server takes the T.
  for {typed, expected} <- [
        {"2027-03-14 19:30", "2027-03-14T19:30"},
        {"2027-03-14T19:30", "2027-03-14T19:30"},
        {"  2027-03-14 19:30 ", "2027-03-14T19:30"}
      ] do
    test "reads the start #{inspect(typed)} as #{expected}" do
      assert DraftEventForm.parse_start(unquote(typed)) == {:ok, unquote(expected)}
    end
  end
end
