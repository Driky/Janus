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
