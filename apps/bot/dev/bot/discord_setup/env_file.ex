defmodule Bot.DiscordSetup.EnvFile do
  @moduledoc """
  The `.env` file `mix discord.setup` writes: shell assignments, one per
  line, that `set -a; . ./.env; set +a` exports.
  """

  @typedoc "A variable name and its value, or `nil` to remove the variable."
  @type setting :: {String.t(), String.t() | nil}

  @doc """
  `content` with each of `settings` set.
  """
  @spec merge(String.t(), [setting()]) :: String.t()
  def merge(content, settings) do
    settings
    |> Enum.reduce(lines(content), &set/2)
    |> Enum.map_join(&(&1 <> "\n"))
  end

  @doc """
  The value `content` gives the variable `name`, or `nil` when it does not
  set it. When several lines set it, the last
  one wins, as in the shell.

  The value is read as the shell reads one word: single quotes, double
  quotes and backslashes work as they do there. Expansions such as `$HOME`
  are taken literally: the shell would expand them, this does not.
  """
  @spec value(String.t(), String.t()) :: String.t() | nil
  def value(content, name) do
    content
    |> lines()
    |> Enum.filter(&assigns?(&1, name))
    |> List.last()
    |> case do
      nil -> nil
      line -> line |> assigned_word(name) |> unquote_word([])
    end
  end

  defp assigned_word(line, name) do
    [_name, word] = String.split(line, name <> "=", parts: 2)
    word
  end

  # Reads one shell word: it ends at the first unquoted space or tab. It
  # goes byte by byte: every character with a meaning here is ASCII, and the
  # bytes of any other character are copied as they come.
  defp unquote_word("", read), do: read |> Enum.reverse() |> IO.iodata_to_binary()

  defp unquote_word(<<blank, _rest::binary>>, read) when blank in [?\s, ?\t],
    do: unquote_word("", read)

  defp unquote_word("'" <> rest, read), do: single_quoted(rest, read)
  defp unquote_word("\"" <> rest, read), do: double_quoted(rest, read)
  defp unquote_word(<<?\\, char, rest::binary>>, read), do: unquote_word(rest, [char | read])
  defp unquote_word(<<char, rest::binary>>, read), do: unquote_word(rest, [char | read])

  # Inside single quotes every character stands for itself.
  defp single_quoted(content, read) do
    case String.split(content, "'", parts: 2) do
      [quoted, rest] -> unquote_word(rest, [quoted | read])
      [unterminated] -> unquote_word("", [unterminated | read])
    end
  end

  # Inside double quotes a backslash escapes only these characters.
  defp double_quoted("", read), do: unquote_word("", read)
  defp double_quoted("\"" <> rest, read), do: unquote_word(rest, read)

  defp double_quoted(<<?\\, char, rest::binary>>, read) when char in ~c"\"\\$`" do
    double_quoted(rest, [char | read])
  end

  defp double_quoted(<<char, rest::binary>>, read), do: double_quoted(rest, [char | read])

  @doc """
  Writes `content` to `path`, if `ignored?` says git ignores that path, so
  the token never ends up in a commit.

  The file is readable and writable by its owner only (mode 0600), so other
  users of the machine cannot read the token. It is written to a temporary
  file beside it, whose mode is set before anything goes in, then renamed
  over `path`: a write cut short leaves the previous file whole.
  """
  @spec write(Path.t(), String.t(), (Path.t() -> boolean())) :: :ok | {:error, String.t()}
  def write(path, content, ignored?) do
    with :ok <- check_ignored(path, ignored?) do
      write_atomically(path, content)
    end
  end

  @doc """
  `:ok` if `ignored?` says git ignores `path`, or the reason to write
  nothing there.
  """
  @spec check_ignored(Path.t(), (Path.t() -> boolean())) :: :ok | {:error, String.t()}
  def check_ignored(path, ignored?) do
    if ignored?.(path) do
      :ok
    else
      {:error,
       "git does not ignore #{path}, so the token could end up in a commit. " <>
         "Nothing was written. Add the file to .gitignore and run mix discord.setup again."}
    end
  end

  @doc """
  Whether git ignores `path`, asked of the repository that holds it with
  `git check-ignore`.
  """
  @spec git_ignored?(Path.t()) :: boolean()
  def git_ignored?(path) do
    {_output, status} =
      System.cmd("git", ["check-ignore", "--quiet", "--", Path.basename(path)],
        cd: Path.dirname(path)
      )

    status == 0
  end

  # The temporary file's name starts with the file's own, so `.env.*` in
  # .gitignore covers it too. :exclusive fails if something, such as a link
  # planted by another user, already has that name.
  defp write_atomically(path, content) do
    temporary_path = "#{path}.setup-#{System.unique_integer([:positive])}.tmp"

    with {:ok, file} <- File.open(temporary_path, [:write, :exclusive, :binary]),
         :ok <- owner_only_then_write(file, temporary_path, content),
         :ok <- File.rename(temporary_path, path) do
      :ok
    else
      {:error, reason} ->
        _ = File.rm(temporary_path)
        {:error, "Could not write #{path}: #{:file.format_error(reason)}"}
    end
  end

  # Closes the file whatever happens, and reports the first error.
  defp owner_only_then_write(file, temporary_path, content) do
    written =
      with :ok <- File.chmod(temporary_path, 0o600) do
        IO.binwrite(file, content)
      end

    closed = File.close(file)
    if written == :ok, do: closed, else: written
  end

  # The lines of the file, without the empty string that splitting leaves
  # after its final line ending.
  defp lines(content) do
    lines = String.split(content, "\n")

    case List.last(lines) do
      "" -> Enum.drop(lines, -1)
      _not_empty -> lines
    end
  end

  defp set({name, nil}, lines), do: Enum.reject(lines, &assigns?(&1, name))

  # Replaces the lines that assign the variable, or adds one at the end.
  defp set({name, value}, lines) do
    assignment = "#{name}=#{quote_value(value)}"

    if Enum.any?(lines, &assigns?(&1, name)) do
      Enum.map(lines, &if(assigns?(&1, name), do: assignment, else: &1))
    else
      lines ++ [assignment]
    end
  end

  # Also matches the assignment a developer may write by hand, indented or
  # behind `export`.
  defp assigns?(line, name) do
    line
    |> String.trim_leading()
    |> String.replace_prefix("export ", "")
    |> String.trim_leading()
    |> String.starts_with?(name <> "=")
  end

  # Inside single quotes the shell takes every character as it is, except
  # the closing quote. A quote in the value closes the quoted part, adds an
  # escaped quote and opens a new quoted part: ' becomes '\''.
  defp quote_value(value) do
    "'" <> String.replace(value, "'", ~S('\'')) <> "'"
  end
end
