defmodule Server.EventPlanning.Domain.TitleTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.Title

  @max_length 100

  property "keeps a title of 1 to 100 characters without the whitespace around it" do
    check all title <- title(1..@max_length),
              leading <- whitespace(),
              trailing <- whitespace() do
      assert {:ok, %Title{value: ^title}} = Title.new(leading <> title <> trailing)
    end
  end

  property "rejects a blank title, a title over 100 characters, and anything that is not a string" do
    invalid =
      one_of([
        whitespace(),
        map(tuple({title((@max_length + 1)..(@max_length * 3)), whitespace()}), fn {title, pad} ->
          pad <> title
        end),
        integer(),
        constant(nil)
      ])

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = Title.new(value)
    end
  end

  # A title that neither starts nor ends with whitespace, of a length in
  # `lengths`, counted in characters as people see them (graphemes).
  defp title(lengths) do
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
