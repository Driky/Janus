defmodule Mix.Tasks.Api.GenTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Mix.Tasks.Api.Gen

  @tag :tmp_dir
  test "runs a client generator's command in the client's folder", %{tmp_dir: tmp_dir} do
    output_file = "ran_in.txt"
    expected_output = tmp_dir <> "\n"

    generator = %{
      name: "Test client",
      command: "sh",
      args: ["-c", "pwd > #{output_file}"],
      cd: tmp_dir,
      env: []
    }

    capture_io(fn -> Gen.run_generator!(generator) end)

    assert File.read!(Path.join(tmp_dir, output_file)) == expected_output
  end

  @tag :tmp_dir
  test "runs a client generator's command with the generator's environment", %{
    tmp_dir: tmp_dir
  } do
    output_file = "mix_env.txt"
    mix_env = "dev"
    expected_output = mix_env <> "\n"

    generator = %{
      name: "Test client",
      command: "sh",
      args: ["-c", "echo $MIX_ENV > #{output_file}"],
      cd: tmp_dir,
      env: [{"MIX_ENV", mix_env}]
    }

    capture_io(fn -> Gen.run_generator!(generator) end)

    assert File.read!(Path.join(tmp_dir, output_file)) == expected_output
  end
end
