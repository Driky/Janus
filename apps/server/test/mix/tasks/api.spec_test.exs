defmodule Mix.Tasks.Api.SpecTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Mix.Tasks.Api.Spec
  alias ServerWeb.ApiSpec
  alias ServerWeb.ApiSpec.Encoder

  @tag :tmp_dir
  test "writes the encoded API spec to the given path", %{tmp_dir: tmp_dir} do
    output_path = Path.join(tmp_dir, "openapi.json")
    expected_json = Encoder.encode!(ApiSpec.spec())

    capture_io(fn -> Spec.run([output_path]) end)

    assert File.read!(output_path) == expected_json
  end

  test "defaults to api/openapi.json at the repository root" do
    # Tests run from apps/server, two levels below the repository root.
    expected_path = Path.expand("../../api/openapi.json")

    assert Spec.default_path() == expected_path
  end
end
