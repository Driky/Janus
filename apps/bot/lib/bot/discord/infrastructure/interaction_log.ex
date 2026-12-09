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

  @doc """
  Runs `handling`, which hands `interaction` on and returns how it ended,
  logs that, and returns it.
  """
  @spec run(Interaction.t(), (-> InteractionOutcome.t())) :: InteractionOutcome.t()
  def run(interaction, handling) do
    Logger.metadata(interaction_id: interaction.id)
    started = System.monotonic_time()
    outcome = handling.()

    duration_ms =
      System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)

    Logger.info(line(interaction, outcome, duration_ms))
    outcome
  after
    Logger.metadata(interaction_id: nil)
  end

  defp line(interaction, outcome, duration_ms) do
    %{user_id: user_id, server_id: server_id} = ActingMember.logged_ids(interaction)

    "Interaction #{interaction.id} (#{what(interaction)}) " <>
      "by member #{user_id} #{where(server_id)} " <>
      "ended in #{duration_ms} ms: #{describe(outcome)}."
  end

  # Discord's interaction types for a slash command, a message component,
  # a button being the only one the consumer hands on, and a form's
  # submission.
  @application_command 2
  @message_component 3
  @modal_submit 5

  # Discord caps a command's name at 32 characters and a custom ID at 100;
  # the gateway's word is not taken for either, so the line gets at most
  # that much of one.
  defp what(%Interaction{type: @application_command, data: data}),
    do: "command #{inspect(data.name, printable_limit: 32, limit: 10)}"

  defp what(%Interaction{type: @message_component, data: data}),
    do: "button, custom ID #{custom_id(data.custom_id)}"

  defp what(%Interaction{type: @modal_submit, data: data}),
    do: "form submission, custom ID #{custom_id(data.custom_id)}"

  defp custom_id(custom_id), do: inspect(custom_id, printable_limit: 100, limit: 10)

  defp where(nil = _server_id), do: "in a direct message"
  defp where(server_id), do: "in Discord server #{server_id}"

  defp describe(:done), do: "done"
  defp describe({:refused, reason}), do: "refused (#{reason})"
  defp describe({:answer_failed, answer}), do: "#{describe(answer)}, but its answer failed"
  defp describe({:not_acknowledged, reason}), do: "not acknowledged (#{reason})"
  defp describe({:crashed, step}), do: "crashed (in its #{step})"
end
