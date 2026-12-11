defmodule Bot.Discord.Infrastructure.ParticipantWithdrewHandler do
  @moduledoc """
  The handler of `ParticipantWithdrew`: a participant withdrew from an
  event, so the bot tells its organizers by a notice posted in the
  event's forum post that mentions them
  (`Bot.Discord.Application.NotifyWithdrawal`, run by
  `Bot.Discord.Infrastructure.EventPosts`).
  """

  @behaviour Bot.Discord.Infrastructure.DomainEventHandler

  alias Bot.Discord.Infrastructure.EventPosts
  alias Janus.Client.ParticipantWithdrew

  require Logger

  @impl true
  def critical?, do: true

  @impl true
  def handle_event(%ParticipantWithdrew{
        id: envelope_id,
        data: %{event_id: event_id, person_id: person_id}
      }) do
    case EventPosts.notify_withdrawal(envelope_id, event_id, person_id) do
      {:ok, _outcome} ->
        :ok

      {:error, failure} = failed ->
        Logger.error(
          "Telling the organizers of event #{event_id} that Person #{person_id} withdrew " <>
            "failed: #{EventPosts.describe_notify(failure)}. The event is frozen until it " <>
            "succeeds."
        )

        failed
    end
  end

  def handle_event(_domain_event), do: :ok
end
