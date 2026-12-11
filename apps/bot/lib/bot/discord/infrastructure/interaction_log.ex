defmodule Bot.Discord.Infrastructure.InteractionLog do
  @moduledoc """
  Logs how each interaction the consumer hands on ended, in one info line,
  so that a member's "nothing happened" can be traced:

      Interaction 1300000000000000004 (command "ping") by member
      80351110224678912 in Discord server 1100000000000000001 ended in
      212 ms: done.

  The line names the interaction by its ID, its command (with its
  subcommand, as `command "event new"`), or the command an autocomplete
  is for (`autocomplete, command "event view"`), the member and
  the Discord server by their IDs, how long it took and how it ended
  (`Bot.Discord.Infrastructure.InteractionOutcome`). It never carries a
  text the member typed.
  """

  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.CommandInvocation
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  require Logger

  @telemetry_event [:bot, :interaction, :ended]

  @doc """
  The `:telemetry` event emitted once per interaction, when it ended: its
  measurement `duration` is how long it took, in native time units, and
  its metadata name the interaction (`interaction_id`, `kind`, which is
  `:command`, `:autocomplete`, `:button`, `:dropdown` or `:form_submission`, and the
  command's `command` and `subcommand`, nil for a command run without one,
  those of the command an autocomplete is for, or the button's,
  dropdown's or form's `custom_id`, as Discord sent them, without the
  log line's caps: a handler that logs them caps them itself), the member and the Discord server
  by their IDs (`member_id`, `server_id`, nil in a direct message, either
  `:unknown` when the interaction does not hold it where Nostrum puts it)
  and how it ended (`outcome`, a
  `t:Bot.Discord.Infrastructure.InteractionOutcome.t/0`).
  """
  @spec telemetry_event() :: [:bot | :interaction | :ended, ...]
  def telemetry_event, do: @telemetry_event

  @doc """
  Runs `handling`, which hands `interaction` on and returns how it ended,
  logs that and emits `telemetry_event/0`, and returns it. Every line
  `handling` logs from its own process carries the interaction's ID in its
  metadata (`interaction_id`); a process it starts does not inherit it.

  A crash of `handling` itself, outside the handler's callbacks, which the
  interaction handling catches, is logged as an error, without the
  arguments its stack frames carry, and ends `{:crashed, :handling}`, so
  the interaction still gets its line.
  """
  @spec run(Interaction.t(), (-> InteractionOutcome.t())) :: InteractionOutcome.t()
  def run(interaction, handling) do
    Logger.metadata(interaction_id: interaction.id)
    started = System.monotonic_time()
    outcome = handle(interaction, handling)
    duration = System.monotonic_time() - started
    handled = handled(interaction)

    Logger.info(line(interaction.id, handled, outcome, duration))
    emit(interaction.id, handled, outcome, duration)
    outcome
  after
    Logger.metadata(interaction_id: nil)
  end

  defp handle(interaction, handling) do
    handling.()
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)
      Logger.error("The handling of the interaction #{interaction.id} crashed: #{crash}")
      {:crashed, :handling}
  end

  # Discord's interaction types for a slash command, a message component,
  # a button or a string select being those the consumer hands on, an
  # autocomplete of a slash command's option, and a form's submission, and
  # the component type of a string select.
  @application_command 2
  @message_component 3
  @application_command_autocomplete 4
  @modal_submit 5
  @string_select 3

  # What was handled, and for whom, as the line and the telemetry event
  # name it.
  defp handled(interaction) do
    %{user_id: user_id, server_id: server_id} = ActingMember.logged_ids(interaction)

    interaction
    |> subject()
    |> Map.merge(%{member_id: user_id, server_id: server_id})
  end

  defp subject(%Interaction{type: @application_command, data: data}),
    do: %{kind: :command, command: data.name, subcommand: CommandInvocation.subcommand(data)}

  # The command's options, what the member typed so far among them, are
  # never named.
  defp subject(%Interaction{type: @application_command_autocomplete, data: data}),
    do: %{kind: :autocomplete, command: data.name, subcommand: CommandInvocation.subcommand(data)}

  # The options picked in a dropdown are never named, as what the member
  # typed is not.
  defp subject(%Interaction{
         type: @message_component,
         data: %{component_type: @string_select} = data
       }),
       do: %{kind: :dropdown, custom_id: data.custom_id}

  defp subject(%Interaction{type: @message_component, data: data}),
    do: %{kind: :button, custom_id: data.custom_id}

  defp subject(%Interaction{type: @modal_submit, data: data}),
    do: %{kind: :form_submission, custom_id: data.custom_id}

  defp line(interaction_id, handled, outcome, duration) do
    duration_ms = System.convert_time_unit(duration, :native, :millisecond)

    "Interaction #{interaction_id} (#{what(handled)}) " <>
      "by member #{handled.member_id} #{where(handled.server_id)} " <>
      "ended in #{duration_ms} ms: #{describe(outcome)}."
  end

  defp emit(interaction_id, handled, outcome, duration) do
    metadata = Map.merge(handled, %{interaction_id: interaction_id, outcome: outcome})
    :telemetry.execute(@telemetry_event, %{duration: duration}, metadata)
  end

  # Discord caps a custom ID at 100 characters; the gateway's word is not
  # taken for it, so the line gets at most that much of one. A command's
  # name is capped alike (`CommandInvocation.logged_name/2`).
  defp what(%{kind: :command, command: command, subcommand: subcommand}),
    do: "command #{CommandInvocation.logged_name(command, subcommand)}"

  defp what(%{kind: :autocomplete, command: command, subcommand: subcommand}),
    do: "autocomplete, command #{CommandInvocation.logged_name(command, subcommand)}"

  defp what(%{kind: :button, custom_id: custom_id}),
    do: "button, custom ID #{inspect(custom_id, printable_limit: 100, limit: 10)}"

  defp what(%{kind: :dropdown, custom_id: custom_id}),
    do: "dropdown, custom ID #{inspect(custom_id, printable_limit: 100, limit: 10)}"

  defp what(%{kind: :form_submission, custom_id: custom_id}),
    do: "form submission, custom ID #{inspect(custom_id, printable_limit: 100, limit: 10)}"

  defp where(nil = _server_id), do: "in a direct message"
  defp where(server_id), do: "in Discord server #{server_id}"

  defp describe(:done), do: "done"
  defp describe({:refused, reason}) when is_atom(reason), do: "refused (#{reason})"

  defp describe({:answer_failed, :done}), do: "done, but its answer failed"

  defp describe({:answer_failed, {:refused, reason}}) when is_atom(reason),
    do: "refused (#{reason}), but its answer failed"

  defp describe({:answer_unknown, :done}), do: "done, but whether its answer arrived is unknown"

  defp describe({:answer_unknown, {:refused, reason}}) when is_atom(reason),
    do: "refused (#{reason}), but whether its answer arrived is unknown"

  defp describe({:not_acknowledged, reason}) when is_atom(reason),
    do: "not acknowledged (#{reason})"

  defp describe({:crashed, step}) when is_atom(step), do: "crashed (in its #{step})"

  # A handler that returns something else is a bug; its line names only
  # the shape of what it returned, never its contents.
  defp describe(other), do: "an outcome the bot does not know (#{Crash.shape(other)})"
end
