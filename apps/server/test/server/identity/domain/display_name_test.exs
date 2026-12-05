defmodule Server.Identity.Domain.DisplayNameTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.Identity.Domain.DisplayName

  @max_length 100

  property "keeps a name of 1 to 100 characters without the whitespace around it" do
    check all name <- name(1..@max_length),
              leading <- whitespace(),
              trailing <- whitespace() do
      assert {:ok, %DisplayName{value: ^name}} = DisplayName.new(leading <> name <> trailing)
    end
  end

  property "rejects a blank name, a name over 100 characters, and anything that is not a string" do
    invalid =
      one_of([
        whitespace(),
        map(tuple({name((@max_length + 1)..(@max_length * 3)), whitespace()}), fn {name, pad} ->
          pad <> name
        end),
        integer(),
        constant(nil)
      ])

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = DisplayName.new(value)
    end
  end

  # A name that neither starts nor ends with whitespace, of a length in
  # `lengths`, counted in characters as people see them.
  defp name(lengths) do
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
