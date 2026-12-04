defmodule ServerWeb.ApiSpec.EncoderTest do
  use ExUnit.Case, async: true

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
end
