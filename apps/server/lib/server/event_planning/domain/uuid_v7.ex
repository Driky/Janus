defmodule Server.EventPlanning.Domain.UuidV7 do
  @moduledoc """
  The form of the context's internal IDs, EventId and PersonId: a UUIDv7
  (version 7, RFC 9562 variant) in the canonical hyphenated lowercase
  form.
  """

  @doc "Whether `value` is a UUIDv7 in the canonical hyphenated lowercase form."
  @spec valid?(term()) :: boolean()
  def valid?(<<a::binary-8, ?-, b::binary-4, ?-, c::binary-4, ?-, d::binary-4, ?-, e::binary-12>>) do
    case Base.decode16(a <> b <> c <> d <> e, case: :lower) do
      {:ok, <<_time::48, 7::4, _rand_a::12, 0b10::2, _rand_b::62>>} -> true
      _other -> false
    end
  end

  def valid?(_value), do: false
end
