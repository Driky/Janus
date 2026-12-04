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
end
