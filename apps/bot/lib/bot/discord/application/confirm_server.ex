defmodule Bot.Discord.Application.ConfirmServer do
  @moduledoc """
  The calls to the server that asking everyone Interested to confirm
  (`Bot.Discord.Application.AskToConfirm`) and bumping a date poll
  (`Bot.Discord.Application.BumpDatePoll`) make, and all they may make:
  those of drawing the post (`Bot.Discord.Application.EventPostServer`),
  which they draw first, reading the event's roster for no Person, and
  claiming and completing their one-time effect.
  Each has the contract of the same call of
  `Bot.Discord.Application.Server`. `Bot.Discord.Infrastructure.ServerClient`
  implements it, and is passed for this port as it is, as for
  `EventPostServer`.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.RosterParticipant

  @doc "As `c:Bot.Discord.Application.Server.get_event/2`."
  @callback get_event(event_id :: String.t(), person_id :: String.t() | nil) ::
              {:ok, Event.t()} | {:error, Server.read_failure()}

  @doc "As `c:Bot.Discord.Application.Server.record_forum_post/2`."
  @callback record_forum_post(event_id :: String.t(), post_id :: String.t()) ::
              {:ok, Event.t()} | {:error, Server.record_failure()}

  @doc "As `c:Bot.Discord.Application.Server.get_event_roster/1`."
  @callback get_event_roster(event_id :: String.t()) ::
              {:ok, [RosterParticipant.t()]} | {:error, Server.read_failure()}

  @doc "As `c:Bot.Discord.Application.Server.claim_one_time_effect/3`."
  @callback claim_one_time_effect(
              effect :: Server.one_time_effect(),
              claimant :: String.t(),
              lease_ms :: pos_integer()
            ) :: {:ok, Server.claim()} | {:error, :unavailable | :rejected}

  @doc "As `c:Bot.Discord.Application.Server.complete_one_time_effect/1`."
  @callback complete_one_time_effect(effect :: Server.one_time_effect()) ::
              :ok | {:error, :unavailable | :rejected}
end
