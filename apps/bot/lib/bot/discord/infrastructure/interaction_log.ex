defmodule Bot.Discord.Infrastructure.InteractionLog do
  @moduledoc """
  Logs how each interaction the consumer hands on ended, in one info line,
  so that a member's "nothing happened" can be traced:

      Interaction 1300000000000000004 (command "ping") by member
      80351110224678912 in Discord server 1100000000000000001 ended in
      212 ms: done.

  The line names the interaction by its ID, its command, the member and
  the Discord server by their IDs, how long it took and how it ended
  (`Bot.Discord.Infrastructure.InteractionOutcome`). It never carries a
  text the member typed.
  """

  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.InteractionOutcome
  alias Nostrum.Struct.Interaction

  require Logger

  @telemetry_event [:bot, :interaction, :ended]

  @doc """
  The `:telemetry` event emitted once per interaction, when it ended: its
  measurement `duration` is how long it took, in native time units, and
  its metadata name the interaction (`interaction_id`, `kind`, which is
  `:command`, `:button` or `:form_submission`, and the command's `command`
  or the button's or form's `custom_id`), the member and the Discord server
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
  logged while it runs carries the interaction's ID in its metadata
  (`interaction_id`).
  """
  @spec run(Interaction.t(), (-> InteractionOutcome.t())) :: InteractionOutcome.t()
  def run(interaction, handling) do
    Logger.metadata(interaction_id: interaction.id)
    started = System.monotonic_time()
    outcome = handling.()
    duration = System.monotonic_time() - started
    handled = handled(interaction)

    Logger.info(line(interaction.id, handled, outcome, duration))
    emit(interaction.id, handled, outcome, duration)
    outcome
  after
    Logger.metadata(interaction_id: nil)
  end

  # Discord's interaction types for a slash command, a message component,
  # a button being the only one the consumer hands on, and a form's
  # submission.
  @application_command 2
  @message_component 3
  @modal_submit 5

  # What was handled, and for whom, as the line and the telemetry event
  # name it.
  defp handled(interaction) do
    %{user_id: user_id, server_id: server_id} = ActingMember.logged_ids(interaction)

    interaction
    |> subject()
    |> Map.merge(%{member_id: user_id, server_id: server_id})
  end

  defp subject(%Interaction{type: @application_command, data: data}),
    do: %{kind: :command, command: data.name}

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

  # Discord caps a command's name at 32 characters and a custom ID at 100;
  # the gateway's word is not taken for either, so the line gets at most
  # that much of one.
  defp what(%{kind: :command, command: command}),
    do: "command #{inspect(command, printable_limit: 32, limit: 10)}"

  defp what(%{kind: :button, custom_id: custom_id}),
    do: "button, custom ID #{inspect(custom_id, printable_limit: 100, limit: 10)}"

  defp what(%{kind: :form_submission, custom_id: custom_id}),
    do: "form submission, custom ID #{inspect(custom_id, printable_limit: 100, limit: 10)}"

  defp where(nil = _server_id), do: "in a direct message"
  defp where(server_id), do: "in Discord server #{server_id}"

  defp describe(:done), do: "done"
  defp describe({:refused, reason}), do: "refused (#{reason})"
  defp describe({:answer_failed, answer}), do: "#{describe(answer)}, but its answer failed"
  defp describe({:not_acknowledged, reason}), do: "not acknowledged (#{reason})"
  defp describe({:crashed, step}), do: "crashed (in its #{step})"
end
