defmodule Janus.Client.Encoder do
  @moduledoc """
  Turns an operation's request body, a generated schema struct, into the
  value `JSON.encode!/1` writes, using the field types oapi_generator writes
  into each schema module's `__fields__/1`: the mirror of
  `Janus.Client.Decoder`.

  A schema struct becomes an object with its fields' names as keys, each
  value encoded with its field's type, and an optional field left nil out
  (`__required__/1` says which are required), while false and a required nil
  are sent; a schema struct in a union (a schema that may be null) is
  encoded as the schema of its module, and one no member of the union
  names raises an `ArgumentError`, while any other struct in a union, such
  as a `DateTime`, is written as it is; a list is encoded element by
  element; anything else, such as a string, is written as it is.
  """

  @doc "Encodes `value` as the type the operation declares for its body."
  @spec encode(term(), term()) :: term()
  def encode(%module{} = value, {module, type}) when is_atom(type) do
    required_names = module.__required__(type)

    # A reduce, not a `for` with the value bound in a filter: such a filter
    # also drops every false or nil value, required ones included.
    Enum.reduce(module.__fields__(type), %{}, fn {name, field_type}, encoded ->
      field_value = Map.fetch!(value, name)

      if field_value == nil and name not in required_names do
        encoded
      else
        Map.put(encoded, Atom.to_string(name), encode(field_value, field_type))
      end
    end)
  end

  # A schema that may be null is a union of the schema and null: a schema
  # struct given is encoded as the schema of its own module. A schema
  # struct no member names is a caller's mistake, which sent as it is would
  # fail far from its cause, or be written in a shape the spec never
  # described. Any other struct, such as the DateTime of a date-time field,
  # is a value JSON.encode! writes itself.
  def encode(%module{} = value, {:union, types} = union) when is_list(types) do
    case Enum.find(types, &match?({^module, type} when is_atom(type), &1)) do
      nil -> unnamed(value, union)
      schema_type -> encode(value, schema_type)
    end
  end

  def encode(values, [element_type]) when is_list(values),
    do: Enum.map(values, &encode(&1, element_type))

  def encode(value, _type), do: value

  # A generated schema module, unlike DateTime or Date, describes its
  # fields with __fields__/1.
  defp unnamed(%module{} = value, union) do
    if function_exported?(module, :__fields__, 1) do
      schema = inspect(module)
      type = inspect(union)

      raise ArgumentError,
            "cannot encode a #{schema} as #{type}: no member of the union is that schema"
    else
      value
    end
  end
end
