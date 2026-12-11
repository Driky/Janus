defmodule Bot.Discord.Domain.Following do
  @moduledoc """
  How the bot makes a Person follow an event's forum post, so the mentions
  and messages posted in it reach them (see
  `docs/spikes/forum-follow-system-line.md`).

  A resolved mention of a user in a message of the post makes them follow
  it, and they still follow it once the mention is edited away. So the
  bot edits the text of the status card, which it owns, to mention them,
  resolving that mention alone, then edits the mention away, resolving
  none: no message is added to the post, the post is not bumped, and an
  edit notifies nobody. Discord's add-member call is never used: it
  leaves a system line per person in the post that nobody can delete.

  A mention that does not resolve makes nobody follow the post: whom it
  follows is the message's resolved mentions, not its text. So every
  other edit of the status card resolves none, and never pulls anyone in.
  """

  @typedoc """
  The text of the status card alone: its content, and the Discord users,
  by Discord user ID, whose mention in it resolves.
  """
  @type text :: %{content: String.t(), mentions: [String.t()]}

  @doc """
  The status card's text that makes the Discord user `discord_user_id`
  follow the post: their mention, resolving for them alone.
  """
  @spec mention(String.t()) :: text()
  def mention(discord_user_id),
    do: %{content: "<@#{discord_user_id}>", mentions: [discord_user_id]}

  @doc """
  The status card's text once the mention is edited away: none, resolving
  no mention. A status card has no text of its own, only its embed.
  """
  @spec cleared() :: text()
  def cleared, do: %{content: "", mentions: []}
end
