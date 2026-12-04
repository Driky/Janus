defmodule Mix.Tasks.Api.Gen.ClientsTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Mix.Tasks.Api.Gen.Clients

  test "regenerates the Elixir client with Mix, then the TypeScript client with Vite+" do
    # Tests run from apps/server, two levels below the repository root.
    expected_generators = [
      %{
        name: "Elixir client",
        command: "mix",
        args: ["generate"],
        cd: Path.expand("../../packages/client_ex"),
        env: [{"MIX_ENV", "dev"}]
      },
      %{
        name: "TypeScript client",
        command: "vp",
        args: ["run", "generate"],
        cd: Path.expand("../../packages/client_ts"),
        env: []
      }
    ]

    assert Clients.generators() == expected_generators
  end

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

    capture_io(fn -> Clients.run_generator!(generator) end)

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

    capture_io(fn -> Clients.run_generator!(generator) end)

    assert File.read!(Path.join(tmp_dir, output_file)) == expected_output
  end

  @tag :tmp_dir
  test "stops with an error naming the client when its generator fails", %{tmp_dir: tmp_dir} do
    exit_status = 3
    expected_message = "Test client generator failed with exit status 3"

    generator = %{
      name: "Test client",
      command: "sh",
      args: ["-c", "exit #{exit_status}"],
      cd: tmp_dir,
      env: []
    }

    capture_io(fn ->
      assert_raise Mix.Error, expected_message, fn -> Clients.run_generator!(generator) end
    end)
  end

  @tag :tmp_dir
  test "stops with an error naming the missing command when it is not on the PATH", %{
    tmp_dir: tmp_dir
  } do
    missing_command = "janus-command-that-does-not-exist"

    expected_message =
      "Test client generator needs janus-command-that-does-not-exist, which is not on the PATH"

    generator = %{
      name: "Test client",
      command: missing_command,
      args: [],
      cd: tmp_dir,
      env: []
    }

    assert_raise Mix.Error, expected_message, fn -> Clients.run_generator!(generator) end
  end
end
