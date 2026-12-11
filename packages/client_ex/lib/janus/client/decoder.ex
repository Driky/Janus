defmodule Janus.Client.Decoder do
  @moduledoc """
  Turns a decoded JSON value into the type a generated operation declares for
  its response, using what oapi_generator writes into each schema module:
  the fields' types in `__fields__/1`, and the fields the schema requires in
  `__required__/1`, which the client's renderer adds (see
  `generator/renderer.ex`).

  A required field is read as null when it is absent, and must match its
  type: one whose type does not allow null must be present, while one whose
  type allows null may be left out and stays nil in the struct, so a body
  from a server that does not have the field yet still decodes. An optional
  field may be absent, and then stays nil in the struct; when present it
  must match its type, so null is accepted only where the type allows it.
  Fields
  the schema does not declare are ignored. A `{module, type}` pair whose
  module lacks either function is reported as an unsupported type.
  """

  alias Janus.Client.Error

  @doc """
  Decodes `value`, as `JSON.decode/1` returns it, into `type`.
  """
  @spec decode(term(), term()) :: {:ok, term()} | {:error, Error.t()}
  def decode(value, {:const, value}), do: {:ok, value}

  def decode(value, {:const, _constant} = type), do: mismatch(type, value)

  def decode(value, {:union, types} = union) when is_list(types) do
    results = Enum.map(types, &decode(value, &1))

    Enum.find(results, &match?({:ok, _decoded}, &1)) ||
      Enum.find(results, &match?({:error, %Error{reason: :unsupported_type}}, &1)) ||
      mismatch(union, value)
  end

  def decode(value, {:enum, values} = type) when is_list(values) do
    if value in values, do: {:ok, value}, else: mismatch(type, value)
  end

  def decode(value, :map) when is_map(value), do: {:ok, value}
  def decode(value, untyped) when untyped in [:any, :unknown], do: {:ok, value}
  def decode(value, :string) when is_binary(value), do: {:ok, value}

  def decode(value, {:string, "date-time"} = type) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, date_time, _utc_offset} -> {:ok, date_time}
      {:error, _parse_error} -> mismatch(type, value)
    end
  end

  def decode(value, {:string, "date"} = type) when is_binary(value),
    do: value |> Date.from_iso8601() |> parsed_or_mismatch(type, value)

  def decode(value, {:string, "time"} = type) when is_binary(value),
    do: value |> Time.from_iso8601() |> parsed_or_mismatch(type, value)

  def decode(value, {:string, _format}) when is_binary(value), do: {:ok, value}
  def decode(value, :integer) when is_integer(value), do: {:ok, value}
  def decode(value, {:integer, _format}) when is_integer(value), do: {:ok, value}
  def decode(value, :number) when is_number(value), do: {:ok, value}
  def decode(value, {:number, _format}) when is_number(value), do: {:ok, value}
  def decode(value, :boolean) when is_boolean(value), do: {:ok, value}
  def decode(value, {:boolean, _format}) when is_boolean(value), do: {:ok, value}
  def decode(nil, :null), do: {:ok, nil}

  def decode(value, primitive)
      when primitive in [:map, :string, :integer, :number, :boolean, :null],
      do: mismatch(primitive, value)

  def decode(value, {primitive, format} = type)
      when primitive in [:string, :integer, :number, :boolean] and is_binary(format),
      do: mismatch(type, value)

  def decode(values, [element_type]) when is_list(values) do
    values
    |> Enum.with_index()
    |> decode_each(fn {value, index} -> value |> decode(element_type) |> at(index) end)
  end

  def decode(value, [_element_type] = type), do: mismatch(type, value)

  def decode(value, {module, type} = schema) when is_atom(module) and is_atom(type) do
    if schema_module?(module), do: decode_schema(value, schema), else: unsupported(schema)
  end

  def decode(_value, type), do: unsupported(type)

  # A required field is read as null when it is absent, so it must match its
  # type with that null: absent, one that is not nullable is rejected and one
  # that is nullable stays nil. An optional field that is absent stays nil in
  # the struct; present, it must match its type, so a null in a field that is
  # not nullable is rejected.
  defp decode_schema(body, {module, type}) when is_map(body) do
    required_names = module.__required__(type)

    present_or_required = fn {name, _field_type} ->
      Map.has_key?(body, Atom.to_string(name)) or name in required_names
    end

    decode_field = fn {name, field_type} ->
      key = Atom.to_string(name)

      with {:ok, field_value} <- body |> Map.get(key) |> decode(field_type) |> at(key),
           do: {:ok, {name, field_value}}
    end

    fields = Enum.filter(module.__fields__(type), present_or_required)

    with {:ok, decoded_fields} <- decode_each(fields, decode_field),
         do: {:ok, struct(module, decoded_fields)}
  end

  defp decode_schema(value, schema), do: mismatch(schema, value)

  # A schema module is one the generator wrote with the client's renderer:
  # `__fields__/1` gives its fields' types and `__required__/1` the fields it
  # requires. Loading it first matters: `function_exported?/3` does not load
  # modules.
  defp schema_module?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__fields__, 1) and
      function_exported?(module, :__required__, 1)
  end

  # Decodes every item in order, or returns the first item's error.
  defp decode_each(items, decode_item) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, decoded} ->
      case decode_item.(item) do
        {:ok, decoded_item} -> {:cont, {:ok, [decoded_item | decoded]}}
        {:error, _error} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, decoded} -> {:ok, Enum.reverse(decoded)}
      {:error, _error} = error -> error
    end
  end

  defp parsed_or_mismatch({:ok, parsed}, _type, _value), do: {:ok, parsed}
  defp parsed_or_mismatch({:error, _parse_error}, type, value), do: mismatch(type, value)

  # Prefixes the path of a mismatch found inside the value at `key`.
  defp at({:error, %Error{details: %{path: path} = details} = error}, key),
    do: {:error, %{error | details: %{details | path: [key | path]}}}

  defp at(result, _key), do: result

  defp unsupported(type),
    do: {:error, %Error{reason: :unsupported_type, details: %{path: [], type: type}}}

  defp mismatch(expected_type, value) do
    details = %{path: [], expected: expected_type, got: value}
    {:error, %Error{reason: :invalid_body, details: details}}
  end
end
