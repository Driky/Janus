defmodule Bot.Discord.Domain.ServerPing do
  @moduledoc """
  A ping of the server, which a member asks for with `/ping` to check that
  the bot reaches it, and the reply the bot gives them. The wording matches
  the web app's server status.
  """

  @typedoc """
  How the ping went: the server answered with a message, or the ping failed.
  Why it failed stays out of the reply, which members see; the bot logs it.
  """
  @type outcome :: {:answered, message :: String.t()} | :failed

  @doc "The text the bot replies with for the ping's outcome."
  @spec reply(outcome()) :: String.t()
  def reply({:answered, message}), do: ~s(Up: the server answered "#{message}" to a ping.)
  def reply(:failed), do: "Down: the ping to the server failed."
end
