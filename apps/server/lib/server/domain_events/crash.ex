defmodule Server.DomainEvents.Crash do
  @moduledoc """
  Formats a crash caught while a durable consumer that runs in the server
  (`Server.DomainEvents.Consumer`) handled a domain event, or failed
  around it, for the log and the crash and parked records, without the
  arguments its stack frames carry or the terms its reason holds, which
  can include what the domain event carried. A generic runner cannot know
  what its handler's exceptions hold: a `MatchError` the value it failed
  on, a `Postgrex.Error` the detail of a constraint, with its key values.

  The bot formats its own crashes the same way; the apps share no code.
  """

  @doc """
  The crash as `Exception.format/3` would print it, except that each stack
  frame shows its function's arity instead of its arguments, and the
  banner holds no runtime term: an error says only its exception's
  module, such as `** (MatchError)`, once normalized, so an Erlang
  `:badarg` shows as `ArgumentError`, and a `Postgrex.Error` from Postgres
  adds its error code, such as `undefined_table`, which holds no value;
  an exit from a call names the call by its arity, an exit keeps its
  reason only when it is an atom, such as `:timeout`, and otherwise says
  only its type; a throw says only the type of the value thrown. The
  stack frames' file and line say where it happened.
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
  The banner `format_without_arguments/3` starts with, alone, for a
  failure logged without its stack frames, such as the database away: an
  error by its exception's module (and Postgres's error code), an exit by
  the call it left (by its arity) and its reason's shape, a throw by the
  type of the value thrown. It holds no runtime term, such as the pool,
  the pids or the options a checkout's exit carries.
  """
  @spec format_banner(Exception.kind(), term()) :: String.t()
  def format_banner(kind, reason), do: banner(kind, reason, [])

  defp banner(:exit, reason, _frames), do: "** (exit) " <> exit_shape(reason)
  defp banner(:throw, value, _frames), do: "** (throw) " <> type_of(value)

  defp banner(:error, reason, frames) do
    case Exception.normalize(:error, reason, frames) do
      %Postgrex.Error{postgres: %{code: code}} when is_atom(code) ->
        "** (Postgrex.Error) " <> Atom.to_string(code)

      %module{} ->
        "** (" <> inspect(module) <> ")"
    end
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
