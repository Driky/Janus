defmodule ServerWeb.ApiSpec.EncoderTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias ServerWeb.ApiSpec.Encoder

  test "encodes as indented JSON ending with a newline" do
    document = %{info: %{title: "Janus API"}}

    expected_json = """
    {
      "info": {
        "title": "Janus API"
      }
    }
    """

    assert Encoder.encode!(document) == expected_json
  end

  # Erlang keeps maps of up to 32 keys sorted but iterates larger maps in hash
  # order, so a spec with more than 32 paths or schemas would otherwise come
  # out in an arbitrary order.
  test "writes the keys of a map with more than 32 entries in sorted order" do
    path_count = 33

    path_names =
      for number <- 1..path_count do
        "/path" <> String.pad_leading(Integer.to_string(number), 2, "0")
      end

    paths = Map.new(path_names, &{&1, %{}})
    document = %{paths: paths}

    %Jason.OrderedObject{values: [{"paths", encoded_paths}]} =
      document
      |> Encoder.encode!()
      |> Jason.decode!(objects: :ordered_objects)

    encoded_keys = Enum.map(encoded_paths.values, fn {key, _value} -> key end)

    assert encoded_keys == Enum.sort(path_names)
  end

  property "writes the keys of every map in sorted order, at any depth" do
    check all document <- json_object() do
      decoded =
        document
        |> Encoder.encode!()
        |> Jason.decode!(objects: :ordered_objects)

      assert unsorted_key_lists(decoded) == []
    end
  end

  # JSON-like documents as the encoder receives them once OpenApiSpex has
  # turned the spec into plain maps: string keys, no nil values. The top map
  # holds up to 40 keys and inner maps grow with the tree, so many maps pass
  # 32 keys, the size from which Erlang no longer iterates a map in sorted
  # order. Strings are short ASCII, which keeps the runs fast and a failing
  # example readable. The empty key, which sorts first, is rare, since two
  # entries of one key make one.
  defp json_object do
    key = frequency([{1, constant("")}, {39, string(:ascii, min_length: 1, max_length: 8)}])
    scalar = one_of([integer(), boolean(), string(:ascii, max_length: 8)])

    json_value =
      tree(scalar, fn child ->
        one_of([list_of(child), object(key, child, [])])
      end)

    object(key, json_value, max_length: 40)
  end

  # A map built from a list of entries, a later entry of a key replacing
  # an earlier one. StreamData's map_of needs as many distinct keys as the
  # map's length, which a map deep in the tree, where the generation size
  # is small, cannot always get: only the empty string, for one.
  defp object(key, value, options) do
    map(list_of(tuple({key, value}), options), &Map.new/1)
  end

  # The key lists of every decoded JSON object, at any depth, that are not in
  # sorted order.
  defp unsorted_key_lists(%Jason.OrderedObject{values: entries}) do
    keys = Enum.map(entries, fn {key, _value} -> key end)
    nested = Enum.flat_map(entries, fn {_key, value} -> unsorted_key_lists(value) end)
    unsorted_here = if keys == Enum.sort(keys), do: [], else: [keys]
    unsorted_here ++ nested
  end

  defp unsorted_key_lists(list) when is_list(list), do: Enum.flat_map(list, &unsorted_key_lists/1)
  defp unsorted_key_lists(_scalar), do: []
end
