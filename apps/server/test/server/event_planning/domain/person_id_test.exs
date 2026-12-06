defmodule Server.EventPlanning.Domain.PersonIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.PersonId

  property "accepts every UUIDv7 and keeps its canonical lowercase form" do
    check all uuid <- uuid(version: 7, variant: 0b10) do
      assert {:ok, %PersonId{value: ^uuid}} = PersonId.new(uuid)
    end
  end

  property "rejects a UUID of another version or variant, and anything that is not a UUID" do
    invalid =
      one_of([
        bind(member_of(Enum.to_list(0..15) -- [7]), &uuid(version: &1, variant: 0b10)),
        bind(member_of([0b00, 0b01, 0b11]), &uuid(version: 7, variant: &1)),
        # A UUIDv7 without its hyphens, or with a character that is not hex.
        map(uuid(version: 7, variant: 0b10), &String.replace(&1, "-", "")),
        map(uuid(version: 7, variant: 0b10), &String.replace(&1, ~r/^./, "g")),
        string(:printable),
        constant(nil)
      ])

    check all value <- invalid do
      assert {:error, {:invalid, _message}} = PersonId.new(value)
    end
  end

  # A UUID with the bits of `opts` and random bits elsewhere, in the
  # canonical hyphenated lowercase form.
  defp uuid(opts) do
    version = Keyword.fetch!(opts, :version)
    variant = Keyword.fetch!(opts, :variant)

    gen all <<a::48, _version::4, b::12, _variant::2, c::62>> <- binary(length: 16) do
      <<a::48, version::4, b::12, variant::2, c::62>>
      |> Base.encode16(case: :lower)
      |> hyphenate()
    end
  end

  defp hyphenate(<<a::binary-8, b::binary-4, c::binary-4, d::binary-4, e::binary-12>>),
    do: Enum.join([a, b, c, d, e], "-")
end
