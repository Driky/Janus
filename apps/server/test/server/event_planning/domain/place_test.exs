defmodule Server.EventPlanning.Domain.PlaceTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.Place

  # Discord's limit on an embed field's value, where the place is shown.
  @max_length 1024

  property "keeps a place of 1 to 1024 characters without the whitespace around it" do
    check all place <- place(1..@max_length),
              leading <- whitespace(),
              trailing <- whitespace() do
      assert {:ok, %Place{value: ^place}} = Place.new(leading <> place <> trailing)
    end
  end

  # The organizers clear the place by leaving the form's field empty, and
  # the cards already show a blank place as none.
  property "takes a blank place as no place" do
    check all blank <- whitespace() do
      assert Place.new(blank) == {:ok, nil}
    end
  end

  # The bound counts the place as kept, the whitespace around it trimmed.
  property "rejects a place over 1024 characters, and anything that is not a string" do
    invalid =
      one_of([
        map(
          tuple(
            {string(:alphanumeric, min_length: @max_length + 1, max_length: @max_length + 50),
             whitespace()}
          ),
          fn {place, pad} -> pad <> place <> pad end
        ),
        integer(),
        constant(nil)
      ])

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = Place.new(value)
    end
  end

  # Postgres text cannot hold U+0000, so the store would fail on it.
  test "rejects a place holding U+0000, with a message that does not repeat it" do
    place = "Hall\u0000B"

    {:error, {:invalid, message}} = Place.new(place)

    refute message =~ "Hall"
  end

  # A place that neither starts nor ends with whitespace, of a length in
  # `lengths`, counted in characters as people see them (graphemes).
  defp place(lengths) do
    gen all middle <-
              string(:printable,
                min_length: max(lengths.first - 2, 0),
                max_length: lengths.last - 2
              ),
            first <- visible_character(),
            last <- visible_character(),
            length <- integer(lengths) do
      (first <> middle <> last) |> String.graphemes() |> Enum.take(length) |> Enum.join()
    end
    |> filter(&(String.trim(&1) == &1 and String.length(&1) in lengths))
  end

  defp visible_character, do: string(Enum.concat([?a..?z, ?A..?Z, ?0..?9, [?é, ?_]]), length: 1)

  defp whitespace, do: string([?\s, ?\t, ?\n], max_length: 3)
end
