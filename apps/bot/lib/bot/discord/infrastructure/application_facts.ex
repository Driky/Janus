defmodule Bot.Discord.Infrastructure.ApplicationFacts do
  @moduledoc """
  The line the consumer logs on READY about the bot's own Discord
  application: the facts that show its Developer Portal settings, and
  nothing else from Discord's answer, which also holds fields such as the
  verify key and the owner's account.
  """

  import Bitwise

  # The application flags behind the Privileged Gateway Intents switches of
  # the Developer Portal's Bot page, under Discord's names: the full intent
  # once the bot is verified, the limited one before.
  @privileged_intent_flags [
    GATEWAY_PRESENCE: 1 <<< 12,
    GATEWAY_PRESENCE_LIMITED: 1 <<< 13,
    GATEWAY_GUILD_MEMBERS: 1 <<< 14,
    GATEWAY_GUILD_MEMBERS_LIMITED: 1 <<< 15,
    GATEWAY_MESSAGE_CONTENT: 1 <<< 18,
    GATEWAY_MESSAGE_CONTENT_LIMITED: 1 <<< 19
  ]

  @doc """
  Describes the application `GET /applications/@me` returned, decoded with
  string keys, or says that the answer lacks one of the facts described.
  """
  @spec describe(term()) :: {:ok, String.t()} | {:error, :missing_settings}
  def describe(
        %{
          "id" => id,
          "name" => name,
          "bot_public" => bot_public,
          "bot_require_code_grant" => bot_require_code_grant,
          "flags" => flags,
          "team" => team
        } = application
      )
      when is_binary(id) and is_binary(name) and is_boolean(bot_public) and
             is_boolean(bot_require_code_grant) and is_integer(flags) and
             (is_nil(team) or
                (is_map(team) and is_binary(:erlang.map_get("id", team)) and
                   is_binary(:erlang.map_get("name", team)))) do
    public_bot = on_off(bot_public)
    requires_code_grant = on_off(bot_require_code_grant)
    privileged_intents = privileged_intents(flags)
    owner = owner(team)
    install_link = install_link(application)

    line =
      "Discord application #{id} (#{name}): public bot #{public_bot}, " <>
        "requires code grant #{requires_code_grant}, " <>
        "privileged intents #{privileged_intents} (flags #{flags}), " <>
        "owned by #{owner}, install link #{install_link}."

    {:ok, line}
  end

  # Discord documents flags as optional, and its API may change.
  def describe(_application), do: {:error, :missing_settings}

  defp on_off(true), do: "on"
  defp on_off(false), do: "off"

  # The user who owns an application without a team is left out: what the
  # line shows is that no team owns it.
  defp owner(nil), do: "a user, not a team"
  defp owner(%{"id" => team_id, "name" => team_name}), do: "team #{team_id} (#{team_name})"

  # The Install Link setting of the Installation page: Custom URL sets
  # custom_install_url; Discord Provided Link sets the default install
  # settings, in install_params and, per installation context, under
  # integration_types_config ("0" a guild install, "1" a user install); None
  # sets neither. Discord leaves out the key of a setting that is not
  # chosen, or answers it as null. Only where the settings are is named,
  # never what they hold.
  @install_settings_places [
    {"install_params", ["install_params"]},
    {"guild install", ["integration_types_config", "0", "oauth2_install_params"]},
    {"user install", ["integration_types_config", "1", "oauth2_install_params"]}
  ]

  defp install_link(%{"custom_install_url" => url}) when not is_nil(url), do: "custom URL"

  defp install_link(application) do
    places =
      for {place, keys} <- @install_settings_places,
          not is_nil(setting_at(application, keys)),
          do: place

    case places do
      [] -> "none"
      places -> "Discord provided (#{Enum.join(places, ", ")})"
    end
  end

  # Unlike get_in/2, which raises on a list or a scalar on the way, anything
  # that is not a map where one is expected counts as no setting: Discord's
  # API may change, and the line comes after /ping is registered.
  defp setting_at(value, []), do: value
  defp setting_at(%{} = map, [key | keys]), do: setting_at(Map.get(map, key), keys)
  defp setting_at(_value, _keys), do: nil

  defp privileged_intents(flags) do
    names =
      for {name, flag} <- @privileged_intent_flags,
          (flags &&& flag) != 0,
          do: Atom.to_string(name)

    case names do
      [] -> "none"
      names -> Enum.join(names, ", ")
    end
  end
end
