defmodule Server.DatabaseNameTest do
  # Every clone and git worktree of the repository uses the one Postgres of
  # compose.yaml. These tests read copies of config/ placed in different
  # checkouts, the way Mix reads it, and compare the database names each one
  # gets.
  #
  # Not async: one test sets the MIX_TEST_PARTITION environment variable.
  use ExUnit.Case, async: false

  @config_directory "config"

  for env <- [:dev, :test] do
    @tag :tmp_dir
    @tag env: env
    test "gives each checkout its own #{env} database", %{tmp_dir: tmp_dir, env: env} do
      first_checkout = Path.join(tmp_dir, "janus")
      second_checkout = Path.join(tmp_dir, "janus-feature")

      first_name = database_name(first_checkout, env)
      second_name = database_name(second_checkout, env)

      refute first_name == second_name
    end
  end

  # The folder name alone does not tell two clones apart when both are called
  # janus, for example ~/work/janus and ~/review/janus: only the hash of the
  # full path does.
  for env <- [:dev, :test] do
    @tag :tmp_dir
    @tag env: env
    test "gives checkouts in folders of the same name their own #{env} databases", %{
      tmp_dir: tmp_dir,
      env: env
    } do
      first_checkout = Path.join([tmp_dir, "work", "janus"])
      second_checkout = Path.join([tmp_dir, "review", "janus"])

      first_name = database_name(first_checkout, env)
      second_name = database_name(second_checkout, env)

      refute first_name == second_name
    end
  end

  # Postgres cuts longer names to this many bytes without an error, which
  # would drop the path hash and let two checkouts share a database again.
  @tag :tmp_dir
  test "keeps the name within Postgres's limit for a long checkout folder name", %{
    tmp_dir: tmp_dir
  } do
    postgres_name_limit = 63

    long_checkout =
      Path.join(tmp_dir, "janus-worktree-for-a-feature-with-a-very-long-branch-name")

    name = database_name(long_checkout, :test)

    assert byte_size(name) <= postgres_name_limit
  end

  @tag :tmp_dir
  test "gives each test partition its own database", %{tmp_dir: tmp_dir} do
    checkout = Path.join(tmp_dir, "janus")
    partition = "3"
    expected_suffix = "_p3"
    previous_partition = System.get_env("MIX_TEST_PARTITION")
    System.put_env("MIX_TEST_PARTITION", partition)
    on_exit(fn -> restore_env("MIX_TEST_PARTITION", previous_partition) end)

    name = database_name(checkout, :test)

    assert String.ends_with?(name, expected_suffix)
  end

  # Reads config/config.exs, and the env file it imports, from a copy of
  # config/ in the given checkout, and returns the Repo's database name.
  defp database_name(checkout, env) do
    config_directory = Path.join([checkout, "apps", "server", "config"])
    File.mkdir_p!(config_directory)
    File.cp_r!(@config_directory, config_directory)

    config_directory
    |> Path.join("config.exs")
    |> Config.Reader.read!(env: env)
    |> get_in([:janus_server, Server.Repo, :database])
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
end
