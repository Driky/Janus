defmodule Bot.Discord.Domain.MentionReply do
  @moduledoc """
  A reply the bot posts in the event post to mention some people at once,
  the confirm request (`Bot.Discord.Domain.ConfirmRequest`) or the bump of a
  date poll (`Bot.Discord.Domain.PollBump`): a line that introduces it, then
  the mentions, over as many messages as Discord's limit on a message's text
  needs, each a whole reply, with the same embed and buttons, so whoever
  opens any of them can act on it. The embed's footer is the reply's marker,
  which names the domain event it is for, so a run that resumes a stopped
  one finds whom it mentioned already.

  This module writes the mentions and reads them back, in one place, so the
  format is never parsed anywhere else.
  """

  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.StatusCard

  # A mention as `mention/1` writes it, read back by `mentioned/2`.
  @mention ~r/<@(\d+)>/

  # Discord's limit on a message's text.
  @max_content 2000

  @typedoc "The embed of a reply: a title, its fields and the marker as its footer."
  @type embed :: %{title: String.t(), fields: [EventCard.field()], footer: String.t()}

  @typedoc """
  One message of a reply: its text, which mentions people, the Discord user
  IDs those mentions resolve for, its embed and its buttons.
  """
  @type message :: %{
          content: String.t(),
          mentions: [String.t()],
          embed: embed(),
          buttons: [StatusCard.control()]
        }

  @doc """
  The messages that mention the Discord users `user_ids`, each once, in the
  order given, after the line `intro`, each with `embed` and `buttons`.
  """
  @spec messages(String.t(), embed(), [StatusCard.control()], [String.t(), ...]) :: [message()]
  def messages(intro, embed, buttons, [_ | _] = user_ids) do
    for mentions <- split(intro, user_ids) do
      %{content: content(intro, mentions), mentions: mentions, embed: embed, buttons: buttons}
    end
  end

  defp content(intro, user_ids), do: intro <> "\n" <> Enum.map_join(user_ids, " ", &mention/1)

  defp mention(user_id), do: "<@#{user_id}>"

  # The mentions in order, in as few messages as Discord's 2000
  # characters of text allow: each message takes mentions while its text
  # still fits. A snowflake has at most 20 digits, so a mention and its
  # space take at most 24 characters, and a message holds at least 80 of
  # them, under the 100 users Discord's allowed mentions take: the
  # characters always bind first.
  defp split(intro, user_ids) do
    user_ids
    |> Enum.chunk_while(
      [],
      fn user_id, taken ->
        if taken != [] and
             String.length(content(intro, Enum.reverse([user_id | taken]))) > @max_content,
           do: {:cont, Enum.reverse(taken), [user_id]},
           else: {:cont, [user_id | taken]}
      end,
      fn taken -> {:cont, Enum.reverse(taken), []} end
    )
  end

  @doc """
  The Discord users whom the reply of marker `marker` mentions, as `posted`,
  messages of the event post, holds it: those of the messages the bot
  posted itself and that carry the marker, never a member's message copying
  them, nor the reply of another domain event.
  """
  @spec mentioned([PostMessage.t()], String.t()) :: MapSet.t(String.t())
  def mentioned(posted, marker) do
    for %PostMessage{own?: true, footer: ^marker, content: content} <- posted,
        [user_id] <- Regex.scan(@mention, content, capture: :all_but_first),
        into: MapSet.new(),
        do: user_id
  end
end
