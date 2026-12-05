defmodule Bot.Discord.Infrastructure.ForumChannels do
  @moduledoc """
  The forums port (`Bot.Discord.Application.Forums`) over Discord's REST
  API, through `Bot.Discord.Infrastructure.DiscordApi`. It translates
  Discord's channel into a `Bot.Discord.Domain.Forum`, so no Discord type
  crosses inward.
  """

  @behaviour Bot.Discord.Application.Forums

  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PermissionOverwrite
  alias Nostrum.Error.ApiError

  # Discord's JSON error codes for a channel the bot cannot see and for a
  # permission it lacks.
  @missing_access 50_001
  @missing_permissions 50_013

  @impl true
  def fetch_forum(forum_id) do
    case discord_api().fetch_channel(String.to_integer(forum_id)) do
      {:ok, channel} -> {:ok, to_forum(channel)}
      {:error, error} -> {:error, refusal(error)}
    end
  end

  @impl true
  def bot_user_id do
    case discord_api().bot_user_id() do
      nil -> {:error, :bot_user_unknown}
      id -> {:ok, Integer.to_string(id)}
    end
  end

  @impl true
  def put_overwrite(forum_id, %PermissionOverwrite{} = overwrite) do
    permission_info = %{
      type: discord_overwrite_type(overwrite.type),
      allow: Integer.to_string(overwrite.allow),
      deny: Integer.to_string(overwrite.deny)
    }

    forum_id
    |> String.to_integer()
    |> discord_api().edit_channel_permissions(String.to_integer(overwrite.id), permission_info)
    |> written()
  end

  @impl true
  def set_tags(forum_id, tags) do
    changes = %{available_tags: Enum.map(tags, &discord_tag/1)}
    modify(forum_id, changes)
  end

  @impl true
  def set_flags(forum_id, flags), do: modify(forum_id, %{flags: flags})

  defp modify(forum_id, changes) do
    forum_id
    |> String.to_integer()
    |> discord_api().modify_channel(changes)
    |> written()
  end

  defp written({:ok}), do: :ok
  defp written({:ok, _channel}), do: :ok
  defp written({:error, error}), do: {:error, refusal(error)}

  # Discord's channel object marks the flags, the overwrites and the tags
  # optional: one it leaves out has none.
  defp to_forum(channel) do
    %Forum{
      id: channel["id"],
      guild_id: channel["guild_id"],
      flags: Map.get(channel, "flags", 0),
      permission_overwrites:
        Enum.map(Map.get(channel, "permission_overwrites", []), &to_overwrite/1),
      available_tags: Enum.map(Map.get(channel, "available_tags", []), &to_tag/1)
    }
  end

  defp to_overwrite(overwrite) do
    %PermissionOverwrite{
      id: overwrite["id"],
      type: overwrite_type(overwrite["type"]),
      allow: String.to_integer(overwrite["allow"]),
      deny: String.to_integer(overwrite["deny"])
    }
  end

  defp overwrite_type(0), do: :role
  defp overwrite_type(1), do: :member

  defp discord_overwrite_type(:role), do: 0
  defp discord_overwrite_type(:member), do: 1

  # A tag not created yet is sent without an ID, which Discord then gives
  # it; the emoji goes back as the admin set it.
  defp discord_tag(%ForumTag{} = tag) do
    fields = %{
      name: tag.name,
      moderated: tag.moderated,
      emoji_id: tag.emoji_id,
      emoji_name: tag.emoji_name
    }

    if tag.id, do: Map.put(fields, :id, tag.id), else: fields
  end

  defp to_tag(tag) do
    %ForumTag{
      id: tag["id"],
      name: tag["name"],
      moderated: tag["moderated"],
      emoji_id: tag["emoji_id"],
      emoji_name: tag["emoji_name"]
    }
  end

  defp refusal(%ApiError{response: %{code: @missing_access}}), do: :missing_access
  defp refusal(%ApiError{response: %{code: @missing_permissions}}), do: :missing_permissions
  defp refusal(error), do: error

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end
