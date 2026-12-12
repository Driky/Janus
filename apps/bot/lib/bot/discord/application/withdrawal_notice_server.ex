defmodule Bot.Discord.Application.WithdrawalNoticeServer do
  @moduledoc """
  The calls to the server that telling the organizers a participant
  withdrew (`Bot.Discord.Application.NotifyWithdrawal`) makes, and all it
  may make: those of drawing the post
  (`Bot.Discord.Application.EventPostServer`), which it hands an event
  with no post recorded, reading how the participant is named in Discord,
  and reading the participant's own participation status in the event,
  from their personal event view. Each has the contract of the same call
  of `Bot.Discord.Application.Server`.
  `Bot.Discord.Infrastructure.ServerClient` implements it, and is passed
  for this port as it is, as for `EventPostServer`.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.PersonalEventView

  @doc "As `c:Bot.Discord.Application.Server.get_event/2`."
  @callback get_event(event_id :: String.t(), person_id :: String.t() | nil) ::
              {:ok, Event.t()} | {:error, Server.read_failure()}

  @doc "As `c:Bot.Discord.Application.Server.record_forum_post/2`."
  @callback record_forum_post(event_id :: String.t(), post_id :: String.t()) ::
              {:ok, Event.t()} | {:error, Server.record_failure()}

  @doc "As `c:Bot.Discord.Application.Server.get_person_discord_account_and_name/1`."
  @callback get_person_discord_account_and_name(person_id :: String.t()) ::
              {:ok, Server.person_naming()} | {:error, Server.read_failure()}

  @doc "As `c:Bot.Discord.Application.Server.get_personal_event_view/2`."
  @callback get_personal_event_view(event_id :: String.t(), person_id :: String.t()) ::
              {:ok, PersonalEventView.t()} | {:error, Server.read_failure()}
end
