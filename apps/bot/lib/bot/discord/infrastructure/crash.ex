defmodule Bot.Discord.Infrastructure.Crash do
  @moduledoc """
  Formats a crash caught while handling an interaction for the log, without
  the arguments its stack frames carry.
  """

  @doc """
  The crash as `Exception.format/3` would print it, except that each stack
  frame shows its function's arity instead of its arguments: the top frame
  of a FunctionClauseError carries them, and an interaction's holds the
  member's names.
  """
  @spec format_without_arguments(Exception.kind(), term(), Exception.stacktrace()) :: String.t()
  def format_without_arguments(kind, reason, stacktrace) do
    frames =
      Enum.map(stacktrace, fn
        {module, function, args, location} when is_list(args) ->
          {module, function, length(args), location}

        frame ->
          frame
      end)

    Exception.format_banner(kind, reason, frames) <> "\n" <> Exception.format_stacktrace(frames)
  end
end
