defmodule Bot.DiscordSetup.EnvFileTest do
  # Not async: each test clears environment variables, which the whole VM
  # shares.
  use ExUnit.Case, async: false
  use ExUnitProperties

  alias Bot.DiscordSetup.EnvFile

  # A git hook runs these tests with git's repository variables set, such
  # as GIT_DIR, which is absolute in a linked worktree: git would then run
  # every command of these tests, and of `EnvFile`, in the repository the
  # hook belongs to, and git init would reinitialise it. They are cleared
  # for each test, as git clears them when it enters another repository,
  # and put back after it.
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

  test "adds each setting as a single-quoted line to an empty file" do
    settings = [
      {"DISCORD_BOT_TOKEN", "a.bot-token"},
      {"DISCORD_TEST_GUILD_ID", "1100000000000000001"}
    ]

    expected = "DISCORD_BOT_TOKEN='a.bot-token'\nDISCORD_TEST_GUILD_ID='1100000000000000001'\n"

    assert EnvFile.merge("", settings) == expected
  end

  test "replaces a setting in place and keeps every other line" do
    content = """
    # Local settings
    DISCORD_BOT_TOKEN='old-token'
    OTHER_SETTING=kept
    """

    expected = """
    # Local settings
    DISCORD_BOT_TOKEN='new-token'
    OTHER_SETTING=kept
    """

    assert EnvFile.merge(content, [{"DISCORD_BOT_TOKEN", "new-token"}]) == expected
  end

  test "replaces a setting written by hand with export" do
    content = "export DISCORD_BOT_TOKEN=old-token\n"
    expected = "DISCORD_BOT_TOKEN='new-token'\n"

    assert EnvFile.merge(content, [{"DISCORD_BOT_TOKEN", "new-token"}]) == expected
  end

  test "removes a setting whose value is nil, as a skipped test guild is" do
    content = """
    DISCORD_BOT_TOKEN='a-token'
    DISCORD_TEST_GUILD_ID='1100000000000000001'
    """

    expected = """
    DISCORD_BOT_TOKEN='a-token'
    """

    assert EnvFile.merge(content, [{"DISCORD_TEST_GUILD_ID", nil}]) == expected
  end

  # Quotes, dollar signs, backslashes and spaces must reach the shell as
  # they are. A value never spans lines: a token or a guild id has none.
  @tag :tmp_dir
  property "the shell reads back every value it is given", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, ".env")
    name = "DISCORD_BOT_TOKEN"

    check all value <- StreamData.string(value_chars()), max_runs: 50 do
      File.write!(path, EnvFile.merge("", [{name, value}]))

      assert sourced(path, name) == value
    end
  end

  property "reads back every value it writes" do
    name = "DISCORD_BOT_TOKEN"

    check all value <- StreamData.string(value_chars()) do
      assert EnvFile.value(EnvFile.merge("", [{name, value}]), name) == value
    end
  end

  for {label, line, expected} <- [
        {"a bare value", "DISCORD_BOT_TOKEN=a.token", "a.token"},
        {"a double-quoted value", ~S(DISCORD_BOT_TOKEN="a \"quoted\" \$token"),
         ~S(a "quoted" $token)},
        {"an exported value", "export DISCORD_BOT_TOKEN='a token'", "a token"},
        {"a value with a comment after it", "DISCORD_BOT_TOKEN=a.token # from the portal",
         "a.token"}
      ] do
    test "reads #{label} written by hand" do
      assert EnvFile.value(unquote(line) <> "\n", "DISCORD_BOT_TOKEN") == unquote(expected)
    end
  end

  test "reads the last of several lines that set a variable, as the shell does" do
    content = "DISCORD_BOT_TOKEN=first\nDISCORD_BOT_TOKEN=second\n"
    expected = "second"

    assert EnvFile.value(content, "DISCORD_BOT_TOKEN") == expected
  end

  test "reads no value for a variable the file does not set" do
    content = "OTHER_SETTING=kept\n"

    assert EnvFile.value(content, "DISCORD_BOT_TOKEN") == nil
  end

  @tag :tmp_dir
  test "refuses to write a file git does not ignore", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, ".env")
    content = "DISCORD_BOT_TOKEN='a-token'\n"
    not_ignored = fn _path -> false end

    assert {:error, message} = EnvFile.write(path, content, not_ignored)
    assert message =~ "git does not ignore #{path}"
    refute File.exists?(path)
  end

  @tag :tmp_dir
  test "leaves the file readable by its owner only, even one others could read", %{
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, ".env")
    readable_by_all = 0o644
    owner_only = 0o600
    File.write!(path, "OTHER_SETTING=kept\n")
    File.chmod!(path, readable_by_all)

    assert EnvFile.write(path, "DISCORD_BOT_TOKEN='a-token'\n", fn _path -> true end) == :ok
    assert Bitwise.band(File.stat!(path).mode, 0o777) == owner_only
  end

  @tag :tmp_dir
  test "replaces the file and leaves no temporary file beside it", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, ".env")
    content = "DISCORD_BOT_TOKEN='new-token'\n"
    File.write!(path, "DISCORD_BOT_TOKEN='old-token'\n")

    assert EnvFile.write(path, content, fn _path -> true end) == :ok
    assert File.read!(path) == content
    assert File.ls!(tmp_dir) == [".env"]
  end

  # Each of these tests runs git in a repository of its own, made in its
  # temporary folder.
  @tag :tmp_dir
  test "finds a path that .gitignore lists ignored by git", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, ".env")
    git_repository!(tmp_dir)
    File.write!(Path.join(tmp_dir, ".gitignore"), ".env\n")

    assert EnvFile.git_ignored?(path)
  end

  @tag :tmp_dir
  test "finds a path that no .gitignore lists not ignored by git", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, ".env")
    git_repository!(tmp_dir)

    refute EnvFile.git_ignored?(path)
  end

  # Letters, digits and every character the shell treats specially.
  defp value_chars do
    shell_special = ~c"'\"$`\\ !*?[]{}()<>|&;#~=%"
    Enum.concat([?a..?z, ?A..?Z, ?0..?9, ~c"._-", shell_special, ~c"é€"])
  end

  defp git_repository!(folder) do
    {_output, 0} = System.cmd("git", ["init", "--quiet", folder])
  end

  defp sourced(path, name) do
    script = ~s(set -a; . "$1"; set +a; printf %s "$#{name}")
    {output, 0} = System.cmd("sh", ["-c", script, "sh", path])
    output
  end
end
