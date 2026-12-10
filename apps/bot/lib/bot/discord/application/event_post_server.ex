defmodule Bot.Discord.Application.EventPostServer do
  @moduledoc """
  The calls to the server that drawing an event's post
  (`Bot.Discord.Application.DrawEventPost`) and updating its status card
  (`Bot.Discord.Application.UpdateStatusCard`) make, and all they may
  make: reading the event and recording its post. Each has the contract of
  the same call of `Bot.Discord.Application.Server`.

  `Bot.Discord.Infrastructure.ServerClient` implements both ports, and is
  passed for this one as it is: it declares `Server` alone, since one
  module declaring two behaviours with shared callbacks draws a
  conflicting-behaviours warning. `Bot.Discord.Infrastructure.TalliedServer`,
  which notes the Discord server of each event read for the status card
  edits, implements this port alone.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.Event

  @doc "As `c:Bot.Discord.Application.Server.get_event/2`."
  @callback get_event(event_id :: String.t(), person_id :: String.t() | nil) ::
              {:ok, Event.t()} | {:error, Server.read_failure()}

  @doc "As `c:Bot.Discord.Application.Server.record_forum_post/2`."
  @callback record_forum_post(event_id :: String.t(), post_id :: String.t()) ::
              {:ok, Event.t()} | {:error, Server.record_failure()}
end
