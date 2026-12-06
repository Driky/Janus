defmodule Server.EventPlanning.Domain.PersonIdTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Server.EventPlanning.Domain.PersonId

  property "accepts every UUIDv7 and keeps its canonical lowercase form" do
    check all uuid <- uuid(version: 7, variant: 0b10) do
      assert {:ok, %PersonId{value: ^uuid}} = PersonId.new(uuid)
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
