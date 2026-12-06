defmodule Server.EventPlanning.Domain.IdempotencyKeyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.IdempotencyKey

  @max_length 100

  property "keeps a key of 1 to 100 characters as it was sent" do
    check all key <- string(:printable, min_length: 1, max_length: @max_length),
              String.length(key) <= @max_length do
      assert {:ok, %IdempotencyKey{value: ^key}} = IdempotencyKey.new(key)
    end
  end
end
