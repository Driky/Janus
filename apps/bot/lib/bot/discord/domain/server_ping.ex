defmodule Bot.Discord.Domain.ServerPing do
  @moduledoc """
  A ping of the server, which a member asks for with `/ping` to check that
  the bot reaches it, and the reply the bot gives them. The wording matches
  the web app's server status.
  """

  @typedoc "How the ping went: the server answered with a message."
  @type outcome :: {:answered, message :: String.t()}

  @doc "The text the bot replies with for the ping's outcome."
  @spec reply(outcome()) :: String.t()
  def reply({:answered, message}), do: ~s(Up: the server answered "#{message}" to a ping.)
end
