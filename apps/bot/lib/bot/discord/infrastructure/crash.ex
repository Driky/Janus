defmodule Bot.Discord.Infrastructure.Crash do
  @moduledoc """
  Formats a crash caught while handling an interaction, or a domain event,
  for the log, without the arguments its stack frames carry or the terms its
  reason holds, which can include a member's names, the interaction's data or
  a domain event's payload.
  """

  @doc """
  The crash as `Exception.format/3` would print it, except that each stack
  frame shows its function's arity instead of its arguments: the top frame
  of a FunctionClauseError carries them, and an interaction's holds the
  member's names. For the same reason an exit from a call, such as
  `GenServer.call/3`'s, names the call by its arity, an exit keeps its
  reason only when it is an atom, such as `:timeout`, and otherwise says
  only its type, and a throw says only the type of the value thrown. An
  error says only its exception's module, such as `** (MatchError)`, once
  normalized, so an Erlang `:badarg` shows as `ArgumentError`: an
  exception's message can carry runtime terms, such as the value a match
  failed on or the map a key was missing from. The stack frames' file and
  line say where it happened.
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

    banner(kind, reason, frames) <> "\n" <> Exception.format_stacktrace(frames)
  end

  @doc """
  The shape of `term`, for a log line that must not carry the values it
  holds: an atom as it is, such as `:card_gone`, a tuple whose first element
  is an atom as that tag and the shapes of its other elements, such as
  `{:error, a binary}`, and any other term by its type, such as `a map` or
  `a Nostrum.Error.ApiError struct`.
  """
  @spec shape(term()) :: String.t()
  def shape(term) when is_atom(term), do: inspect(term)

  def shape(term) when tuple_size(term) > 0 and is_atom(elem(term, 0)),
    do: "{" <> Enum.map_join(Tuple.to_list(term), ", ", &shape/1) <> "}"

  def shape(term), do: type_of(term)

  defp banner(:exit, reason, _frames), do: "** (exit) " <> exit_shape(reason)
  defp banner(:throw, value, _frames), do: "** (throw) " <> type_of(value)

  defp banner(:error, reason, frames) do
    %module{} = Exception.normalize(:error, reason, frames)
    "** (" <> inspect(module) <> ")"
  end

  # An exit from a call names the call by its arity, and its own reason
  # the same way as any exit's; an atom, such as :timeout, is kept, and
  # any other reason is told by its type.
  defp exit_shape({reason, {module, function, args}})
       when is_atom(module) and is_atom(function) and is_list(args) do
    "exited in: " <>
      Exception.format_mfa(module, function, length(args)) <>
      "\n    ** (EXIT) " <> exit_shape(reason)
  end

  defp exit_shape(reason) when is_atom(reason), do: Exception.format_exit(reason)
  defp exit_shape(reason), do: type_of(reason)

  defp type_of(term) when is_atom(term), do: "an atom"
  defp type_of(term) when is_binary(term), do: "a binary"
  defp type_of(term) when is_bitstring(term), do: "a bitstring"
  defp type_of(term) when is_integer(term), do: "an integer"
  defp type_of(term) when is_float(term), do: "a float"
  defp type_of(term) when is_list(term), do: "a list"
  defp type_of(term) when is_tuple(term), do: "a tuple of #{tuple_size(term)} elements"
  defp type_of(%module{}), do: "a #{inspect(module)} struct"
  defp type_of(term) when is_map(term), do: "a map"
  defp type_of(term) when is_function(term), do: "a function"
  defp type_of(term) when is_pid(term), do: "a pid"
  defp type_of(term) when is_port(term), do: "a port"
  # The one type left once every other clause failed.
  defp type_of(_reference), do: "a reference"
end
