defmodule Janus.Client.DomainEvents do
  @moduledoc """
  Decodes one domain event, the JSON envelope the server publishes, into
  the struct of its variant (such as `Janus.Client.RosterChanged`).

  It reads the envelope's discriminator (`type`), finds the variant in the
  generated `Janus.Client.DomainEvent` (written from the spec's
  discriminator mapping by `mix generate`), and decodes the envelope with
  `Janus.Client.Decoder`: `id` stays a string, `occurred_at` becomes a
  `DateTime`, `data` the variant's payload struct.

  This is what a transport of the event stream calls on each event it
  receives; it is not that transport.
  """

  alias Janus.Client.Decoder
  alias Janus.Client.Error

  # The generated union module, passed to decode/2 as an argument: `mix
  # generate` empties lib/generated and compiles this module before writing
  # that one again, and a call written to the module itself would warn then.
  @union Janus.Client.DomainEvent

  @doc """
  Decodes `envelope`, as `JSON.decode/1` returns it, into the struct of the
  variant its discriminator names.

  A type this client does not know yet returns an error whose reason is
  `:unknown_event_type` (see `Janus.Client.Error`). An envelope that is not
  a JSON object, or whose type is missing or not a string, is not a domain
  event at all: its reason is `:invalid_body`. So is that of an envelope
  missing a field its variant's schema requires, or holding a declared
  field, at the top level or in `data`, that does not match its type.

  A field the schema does not declare is ignored, not rejected, as
  everywhere in `Janus.Client.Decoder`: the server deploys first and may
  add one before this client knows it.
  """
  @spec decode(term()) :: {:ok, Janus.Client.DomainEvent.t()} | {:error, Error.t()}
  def decode(envelope), do: decode(envelope, @union)

  defp decode(envelope, union) when is_map(envelope) do
    property = union.__discriminator__()

    with {:ok, type} <- fetch_type(envelope, property) do
      case Map.fetch(union.__variants__(), type) do
        {:ok, variant} -> Decoder.decode(envelope, {variant, :t})
        :error -> {:error, %Error{reason: :unknown_event_type, details: %{type: type}}}
      end
    end
  end

  defp decode(envelope, _union), do: invalid_body([], :map, envelope)

  defp fetch_type(envelope, property) do
    case Map.get(envelope, property) do
      type when is_binary(type) -> {:ok, type}
      other -> invalid_body([property], :string, other)
    end
  end

  # The same error, with the same details, as Janus.Client.Decoder gives a
  # value that does not match its type.
  defp invalid_body(path, expected, got) do
    details = %{path: path, expected: expected, got: got}
    {:error, %Error{reason: :invalid_body, details: details}}
  end
end
