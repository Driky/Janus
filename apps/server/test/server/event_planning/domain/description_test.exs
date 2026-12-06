defmodule Server.EventPlanning.Domain.DescriptionTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.Description

  @max_length 4000

  property "keeps a description of 0 to 4000 characters as it was written" do
    check all description <- description(0..@max_length) do
      assert {:ok, %Description{value: ^description}} = Description.new(description)
    end
  end

  # A description of a length in `lengths`, counted in characters as
  # people see them (graphemes), whitespace around it included.
  defp description(lengths) do
    gen all text <- string(:printable, max_length: lengths.last),
            padding <- string([?\s, ?\n], max_length: 2) do
      padding <> text <> padding
    end
    |> filter(&(String.length(&1) in lengths))
  end
end
