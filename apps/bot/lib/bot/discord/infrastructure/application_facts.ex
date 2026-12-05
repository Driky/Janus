defmodule Bot.Discord.Infrastructure.ApplicationFacts do
  @moduledoc """
  The line the consumer logs on READY about the bot's own Discord
  application: the facts that show its Developer Portal settings, and
  nothing else from Discord's answer, which also holds fields such as the
  verify key and the owner's account.
  """

  @doc """
  Describes the application `GET /applications/@me` returned, decoded with
  string keys.
  """
  @spec describe(map()) :: String.t()
  def describe(application) do
    %{
      "id" => id,
      "name" => name,
      "bot_public" => bot_public,
      "bot_require_code_grant" => bot_require_code_grant,
      "flags" => flags,
      "team" => %{"id" => team_id, "name" => team_name}
    } = application

    public_bot = on_off(bot_public)
    requires_code_grant = on_off(bot_require_code_grant)
    privileged_intents = privileged_intents(flags)

    "Discord application #{id} (#{name}): public bot #{public_bot}, " <>
      "requires code grant #{requires_code_grant}, " <>
      "privileged intents #{privileged_intents} (flags #{flags}), " <>
      "owned by team #{team_id} (#{team_name}), install link none."
  end

  defp on_off(true), do: "on"
  defp on_off(false), do: "off"

  defp privileged_intents(0), do: "none"
end
