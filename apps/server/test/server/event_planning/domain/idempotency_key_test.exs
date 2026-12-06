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

  property "rejects an empty key, a key over 100 characters, and anything that is not a string" do
    invalid =
      one_of([
        constant(""),
        string(:alphanumeric, min_length: @max_length + 1, max_length: @max_length * 2),
        integer(),
        constant(nil)
      ])

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = IdempotencyKey.new(value)
    end
  end
end
