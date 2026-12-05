defmodule Janus.Client.DecoderTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Decoder
  alias Janus.Client.Error
  alias Janus.Client.PingResponse

  @ping_response_type {PingResponse, :t}

  describe "a constant" do
    for {label, body} <- [
          {"holds another value", %{"message" => "ping"}},
          {"is null", %{"message" => nil}},
          {"is missing", %{}},
          {"holds another type", %{"message" => 1}}
        ] do
      test "is rejected when it #{label}" do
        body = unquote(Macro.escape(body))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} =
                 Decoder.decode(body, @ping_response_type)
      end
    end
  end

  describe "a schema" do
    # The server deploys before the bot, so a field it adds reaches bots that
    # do not know it yet.
    test "ignores a field it does not declare" do
      body = %{"message" => "pong", "served_at" => "2026-12-05T10:00:00Z"}
      expected_response = %PingResponse{message: "pong"}

      assert Decoder.decode(body, @ping_response_type) == {:ok, expected_response}
    end

    for {label, body} <- [
          {"a string", "pong"},
          {"a list", [%{"message" => "pong"}]},
          {"null", nil}
        ] do
      test "is rejected when the body is #{label} instead of an object" do
        body = unquote(Macro.escape(body))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} =
                 Decoder.decode(body, @ping_response_type)
      end
    end
  end

  describe "a primitive" do
    for {type, value} <- [
          {:string, "pong"},
          {{:string, "uuid"}, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"},
          {:integer, 42},
          {{:integer, "int64"}, 42},
          {:number, 4.2},
          {:number, 42},
          {{:number, "double"}, 4.2},
          {:boolean, false},
          {{:boolean, "flag"}, true},
          {:null, nil}
        ] do
      test "decodes #{inspect(value)} as itself for #{inspect(type)}" do
        type = unquote(Macro.escape(type))
        value = unquote(Macro.escape(value))

        assert Decoder.decode(value, type) == {:ok, value}
      end
    end

    for {type, value} <- [
          {:string, 1},
          {:string, nil},
          {{:string, "uuid"}, 1},
          {:integer, 4.2},
          {:integer, "42"},
          {{:integer, "int64"}, 4.2},
          {:number, "4.2"},
          {{:number, "double"}, nil},
          {:boolean, "true"},
          {{:boolean, "flag"}, 1},
          {:null, 0},
          {:null, false}
        ] do
      test "rejects #{inspect(value)} for #{inspect(type)}" do
        type = unquote(Macro.escape(type))
        value = unquote(Macro.escape(value))
        expected_reason = :invalid_body

        assert {:error, %Error{reason: ^expected_reason}} = Decoder.decode(value, type)
      end
    end
  end
end
