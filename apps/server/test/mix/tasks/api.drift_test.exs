defmodule Mix.Tasks.Api.DriftTest do
  use ExUnit.Case, async: false

  alias Mix.Tasks.Api.Drift

  @spec_path "api/openapi.json"
  @client_path "packages/client_ts/src/openapi.ts"
  @server_path "apps/server"

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  # A git hook runs these tests with git's repository variables set, such
  # as GIT_DIR, which is absolute in a linked worktree: git would then run
  # every command of these tests, and of the task, in the repository the
  # hook belongs to, not in the test's own folder. They are cleared for
  # each test, as git clears them when it enters another repository, and
  # put back after it.
  setup do
    {names, 0} = System.cmd("git", ["rev-parse", "--local-env-vars"])
    names = String.split(names)
    saved = Map.new(names, &{&1, System.get_env(&1)})
    Enum.each(names, &System.delete_env/1)

    on_exit(fn ->
      Enum.each(saved, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end)
  end

  @tag :tmp_dir
  test "passes when the spec and the generated clients match the last commit", %{
    tmp_dir: tmp_dir
  } do
    expected_message = "The spec and the generated clients match the last commit."
    server_directory = commit_repository(tmp_dir)

    Drift.run([server_directory])

    assert_received {:mix_shell, :info, [^expected_message]}
  end

  # A git hook sets GIT_DIR, absolute in a linked worktree, which would
  # make git take the folder the task runs in as the root of the repository
  # it names, so every generated file would read as deleted.
  @tag :tmp_dir
  test "compares with the repository that holds the folder even when GIT_DIR names it", %{
    tmp_dir: tmp_dir
  } do
    expected_message = "The spec and the generated clients match the last commit."
    server_directory = commit_repository(tmp_dir)
    System.put_env("GIT_DIR", Path.join(tmp_dir, ".git"))

    Drift.run([server_directory])

    assert_received {:mix_shell, :info, [^expected_message]}
  end

  @tag :tmp_dir
  test "fails and prints the diff when a committed file differs", %{tmp_dir: tmp_dir} do
    regenerated_spec = ~s({"openapi": "3.0.0", "paths": {}}\n)
    expected_diff_line = ~s(+{"openapi": "3.0.0", "paths": {}})

    expected_message =
      "The spec or a generated client differs from the last commit. " <>
        "Run `mix api.gen` in apps/server and commit the result."

    server_directory = commit_repository(tmp_dir)
    write_file(tmp_dir, @spec_path, regenerated_spec)

    assert_raise Mix.Error, expected_message, fn -> Drift.run([server_directory]) end

    assert_received {:mix_shell, :info, [diff]}
    assert diff =~ @spec_path
    assert diff =~ expected_diff_line
  end

  @tag :tmp_dir
  test "fails and lists the file when a generator adds a file that is not committed", %{
    tmp_dir: tmp_dir
  } do
    new_schema_path = "packages/client_ex/lib/generated/new_schema.ex"

    expected_message =
      "The spec or a generated client differs from the last commit. " <>
        "Run `mix api.gen` in apps/server and commit the result."

    server_directory = commit_repository(tmp_dir)
    write_file(tmp_dir, new_schema_path, "defmodule Janus.Client.NewSchema do\nend\n")

    assert_raise Mix.Error, expected_message, fn -> Drift.run([server_directory]) end

    assert_received {:mix_shell, :info, [report]}
    assert report =~ new_schema_path
  end

  @tag :tmp_dir
  test "fails when a regenerated file is staged but not committed", %{tmp_dir: tmp_dir} do
    regenerated_client = "export interface paths { \"/api/ping\": {} }\n"

    expected_message =
      "The spec or a generated client differs from the last commit. " <>
        "Run `mix api.gen` in apps/server and commit the result."

    server_directory = commit_repository(tmp_dir)
    write_file(tmp_dir, @client_path, regenerated_client)
    git!(tmp_dir, ["add", @client_path])

    assert_raise Mix.Error, expected_message, fn -> Drift.run([server_directory]) end
  end

  # git can succeed and still write a warning, for example when core.autocrlf
  # is set and a generated file has CRLF line endings that git would turn into
  # the committed LF ones. The content matches the last commit, so the warning
  # is not drift, and `mix api.gen` could not make it go away: it is shown as
  # git wrote it, through the Mix shell, as the task's other output is.
  @tag :tmp_dir
  test "passes when git warns about a file it still finds unchanged, showing the warning", %{
    tmp_dir: tmp_dir
  } do
    spec_with_crlf = ~s({"openapi": "3.0.0"}\r\n)
    expected_message = "The spec and the generated clients match the last commit."
    expected_warning = "in the working copy of '#{@spec_path}', CRLF will be replaced by LF"
    server_directory = commit_repository(tmp_dir)
    git!(tmp_dir, ["config", "core.autocrlf", "input"])
    write_file(tmp_dir, @spec_path, spec_with_crlf)

    Drift.run([server_directory])

    assert_received {:mix_shell, :info, [^expected_message]}
    assert_received {:mix_shell, :error, [warning]}
    assert warning =~ expected_warning
  end

  # A repository whose first commit is not made yet has no HEAD to compare
  # with, so git itself fails.
  @tag :tmp_dir
  test "fails with git's own error when git cannot compare with the last commit", %{
    tmp_dir: tmp_dir
  } do
    git_error = "bad revision 'HEAD'"
    git!(tmp_dir, ["init", "--quiet"])

    error = assert_raise Mix.Error, fn -> Drift.run([tmp_dir]) end

    assert error.message =~ git_error
  end

  # Work in progress elsewhere in the repository is not contract drift, so the
  # check can run before a push from a working tree that is not clean.
  # Hand-written files sit beside the generated ones in api/ and packages/;
  # regenerating never changes them, so an edit there is not drift either.
  for %{label: label, path: path} <- [
        %{label: "a changed committed file", path: "apps/server/mix.exs"},
        %{label: "a new file", path: "apps/server/notes.txt"},
        %{label: "a changed hand-written file in packages", path: "packages/client_ex/mix.exs"},
        %{label: "a new hand-written file in api", path: "api/NOTES.md"}
      ] do
    @tag :tmp_dir
    @tag path: path
    test "ignores #{label} outside the spec and the generated clients", %{
      tmp_dir: tmp_dir,
      path: path
    } do
      content = "work in progress\n"
      expected_message = "The spec and the generated clients match the last commit."
      server_directory = commit_repository(tmp_dir)
      write_file(tmp_dir, path, content)

      Drift.run([server_directory])

      assert_received {:mix_shell, :info, [^expected_message]}
    end
  end

  # A repository shaped like this one: the spec, a generated client, a
  # hand-written file beside the generated ones and the server app, all
  # committed. Returns the server app's folder, where the task
  # runs.
  defp commit_repository(root) do
    write_file(root, @spec_path, ~s({"openapi": "3.0.0"}\n))
    write_file(root, @client_path, "export interface paths {}\n")
    write_file(root, "packages/client_ex/mix.exs", "")
    write_file(root, Path.join(@server_path, "mix.exs"), "")

    git!(root, ["init", "--quiet"])
    git!(root, ["add", "--all"])
    git!(root, ["commit", "--quiet", "--message", "Initial commit"])

    Path.join(root, @server_path)
  end

  defp write_file(root, relative_path, content) do
    path = Path.join(root, relative_path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
  end

  # Runs git with a fixed identity and no signing, so commits work the same on
  # a CI runner with no git identity and on a machine that signs its commits.
  defp git!(root, args) do
    config = [
      "-c",
      "user.name=Test",
      "-c",
      "user.email=test@example.com",
      "-c",
      "commit.gpgsign=false"
    ]

    {_output, 0} = System.cmd("git", config ++ args, cd: root, stderr_to_stdout: true)
  end
end
