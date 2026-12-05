defmodule Bot.Discord.Domain.ForumSetup do
  @moduledoc """
  The setup of a server's forum channel, which a server admin asks for
  with `/setup`, picking the forum, and the reply the bot gives them. The
  reply names the channel as a mention (`<#id>`), which Discord shows as
  its name, and, when the setup failed, says what to do in words an admin
  can act on.
  """

  @typedoc "How the setup of the forum whose ID it holds went."
  @type outcome :: {:locked, forum_id :: String.t()}

  @doc "The text the bot replies with for the setup's outcome."
  @spec reply(outcome()) :: String.t()
  def reply({:locked, forum_id}) do
    "#{mention(forum_id)} is now the forum where I post events. It is locked: only I " <>
      "create posts and set tags; members can still reply, react and follow posts."
  end

  defp mention(channel_id), do: "<##{channel_id}>"
end
