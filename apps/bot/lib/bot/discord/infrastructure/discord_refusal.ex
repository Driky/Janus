defmodule Bot.Discord.Infrastructure.DiscordRefusal do
  @moduledoc """
  Turns an error from Discord's REST API into the refusal the use cases
  reply on (see `Bot.Discord.Domain.ForumSetup.refusal/0`): Discord's
  codes for a channel the bot cannot see (50001), for a permission it
  lacks (50013), for a second pinned post in a forum (30047), for a
  message that no longer exists (10008), for a channel, such as a forum
  post, that no longer exists (10003) and for an operation on a post
  Discord closed, such as an edit of a message in it (50083), become
  refusals, and a failure on Discord's side that may pass (a 5xx, a 429
  Nostrum did not wait out, direct message channels opened too fast
  (40003), a connection that died, a timeout) becomes
  `{:discord_unavailable, error}`, which a use case may try again, the
  error kept for the log; anything else comes back as it is, for the log.
  """

  alias Nostrum.Error.ApiError

  @missing_access 50_001
  @missing_permissions 50_013
  @another_post_pinned 30_047
  @unknown_message 10_008
  @unknown_channel 10_003
  @post_closed 50_083
  @direct_messages_too_fast 40_003

  @doc "The refusal Discord's `error` stands for."
  @spec from_error(term()) ::
          :missing_access
          | :missing_permissions
          | :another_post_pinned
          | :unknown_message
          | :unknown_channel
          | :post_closed
          | {:discord_unavailable, term()}
          | term()
  def from_error(%ApiError{response: %{code: @missing_access}}), do: :missing_access
  def from_error(%ApiError{response: %{code: @missing_permissions}}), do: :missing_permissions
  def from_error(%ApiError{response: %{code: @another_post_pinned}}), do: :another_post_pinned
  def from_error(%ApiError{response: %{code: @unknown_message}}), do: :unknown_message
  def from_error(%ApiError{response: %{code: @unknown_channel}}), do: :unknown_channel
  def from_error(%ApiError{response: %{code: @post_closed}}), do: :post_closed

  def from_error(%ApiError{response: %{code: @direct_messages_too_fast}} = error),
    do: {:discord_unavailable, error}

  def from_error(%ApiError{status_code: status} = error)
      when is_integer(status) and (status >= 500 or status == 429),
      do: {:discord_unavailable, error}

  def from_error({:connection_died, _reason} = error), do: {:discord_unavailable, error}
  def from_error(:timeout = error), do: {:discord_unavailable, error}
  def from_error(error), do: error
end
