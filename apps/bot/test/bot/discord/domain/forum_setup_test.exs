defmodule Bot.Discord.Domain.ForumSetupTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ForumSetup

  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"

  test "replies that the picked forum is where the bot posts events, locked, with the Start here post pinned" do
    expected_reply =
      "<#1578694137836732426> is now the forum where I post events. It is locked: only I " <>
        "create posts and set tags; members can still reply, react and follow posts. " <>
        "<#1578694137836750001> is pinned there, with the New event and My to-do list " <>
        "buttons."

    assert ForumSetup.reply({:locked, @forum_id, @post_id}) == expected_reply
  end

  # Each failure says what went wrong and what the Discord server admin can do
  # about it.
  for {label, outcome, expected_reply} <- [
        {"the member is no Discord server admin",
         {:not_discord_server_admin, "1578694137836732426"},
         "Only Discord server admins can run /setup, so I left <#1578694137836732426> as it was."},
        {"the picked channel is not a forum", {:not_a_forum, "1578694137836732426"},
         "<#1578694137836732426> is not a forum channel. Run /setup again and pick a forum channel."},
        {"the forum's tags would exceed Discord's limit",
         {:too_many_tags, "1578694137836732426", 23},
         "<#1578694137836732426> would have 23 tags once I add mine, and Discord allows 20. " <>
           "Delete some of its tags, then run /setup again."},
        {"tags added during the setup would exceed Discord's limit",
         {:too_many_tags_partly_locked, "1578694137836732426", 21},
         "<#1578694137836732426> is partly locked: its tags changed while I set it up, and it " <>
           "would now have 21 tags once I add mine, and Discord allows 20. Delete some of " <>
           "its tags, then run /setup again."},
        {"the bot cannot see the forum",
         {:discord_refused, "1578694137836732426", :read, :missing_access},
         "I cannot see <#1578694137836732426>. Give me View Channel there, then run /setup again."},
        {"the bot may not read the forum",
         {:discord_refused, "1578694137836732426", :read, :missing_permissions},
         "Discord would not let me read <#1578694137836732426>. Give my role View Channel " <>
           "there, then run /setup again."},
        {"the bot may not change the forum's permissions",
         {:discord_refused, "1578694137836732426", :permissions, :missing_permissions},
         "Discord would not let me change who may post in <#1578694137836732426>. Give my role " <>
           "Manage Roles, and View Channel, Send Messages, Send Messages in Threads, Manage " <>
           "Threads, Embed Links and Read Message History, which I give myself there. If my " <>
           "role has them all, a permission overwrite on the forum allows or denies a permission my role lacks: " <>
           "remove that permission from it. Then run /setup again."},
        {"the bot may not edit the forum's tags",
         {:discord_refused, "1578694137836732426", :tags, :missing_permissions},
         "Discord would not let me edit <#1578694137836732426>. Give my role Manage Channels, " <>
           "then run /setup again."},
        {"the bot may not edit the forum's flags",
         {:discord_refused, "1578694137836732426", :flags, :missing_permissions},
         "Discord would not let me edit <#1578694137836732426>. Give my role Manage Channels, " <>
           "then run /setup again."},
        {"Discord refuses for another reason",
         {:discord_refused, "1578694137836732426", :tags, {:status, 500}},
         "Discord refused to set up <#1578694137836732426>. Run /setup again; if it keeps " <>
           "failing, the bot's log says why."},
        {"the bot is still connecting to Discord", {:still_connecting, "1578694137836732426"},
         "I am still connecting to Discord, so I could not set up <#1578694137836732426>. " <>
           "Try /setup again in a minute."},
        {"the server cannot save the locked forum",
         {:server_failed, "1578694137836732426", :unreachable},
         "<#1578694137836732426> is locked, but I could not save it as this server's forum: " <>
           "the Janus server could not be reached or failed to answer. Run /setup again."},
        {"the server refuses the bot's API token",
         {:server_failed, "1578694137836732426", :unauthorized},
         "<#1578694137836732426> is locked, but I could not save it as this server's forum: " <>
           "the Janus server refused my API token. Running /setup again will not help; ask " <>
           "whoever runs the bot to check its API token."},
        {"the server refuses the request or answers it unexpectedly",
         {:server_failed, "1578694137836732426", :rejected},
         "<#1578694137836732426> is locked, but I could not save it as this server's forum: " <>
           "the Janus server refused the request or answered it in a way I did not expect. " <>
           "Running /setup again will not help; ask whoever runs the bot, whose log says why."},
        {"the server counts the member as no Discord server admin",
         {:server_failed, "1578694137836732426", :not_discord_server_admin},
         "<#1578694137836732426> is locked, but I could not save it as this server's forum: " <>
           "the Janus server says only Discord server admins can run /setup, and it does not " <>
           "count you as one here. Ask a Discord server admin to run /setup."},
        {"the setup crashed", :crashed,
         "Setup failed because of an error in the bot. Run /setup again; if it keeps failing, " <>
           "the bot's log says why."}
      ] do
    test "replies what to do when #{label}" do
      assert ForumSetup.reply(unquote(Macro.escape(outcome))) == unquote(expected_reply)
    end
  end

  # The forum is locked and saved by then; the reply says which permission
  # the post needs where Discord said one is missing, and that a rerun,
  # which finds the post again, finishes it.
  for {label, step, refusal, fix} <- [
        {"the bot cannot see the forum", :list_open_posts, :missing_access,
         "Give me View Channel there."},
        {"the bot may not read the forum again", :read, :missing_permissions,
         "Give my role View Channel there."},
        {"the bot may not list the closed posts", :list_closed_posts, :missing_permissions,
         "Give my role Read Message History there, which I need to find its closed posts."},
        {"Discord answers Missing Access to listing the closed posts", :list_closed_posts,
         :missing_access,
         "Give my role Read Message History there, which I need to find its closed posts."},
        {"the bot may not create the post", :create, :missing_permissions,
         "Give my role Send Messages there, which I need to create the post."},
        {"the bot may not pin the post", :pin, :missing_permissions,
         "Give my role Manage Threads there, which I need to pin, unpin, reopen or delete posts."},
        {"the bot may not unpin another post", :unpin, :missing_permissions,
         "Give my role Manage Threads there, which I need to pin, unpin, reopen or delete posts."},
        {"the bot may not reopen the post", :reopen, :missing_permissions,
         "Give my role Manage Threads there, which I need to pin, unpin, reopen or delete posts."},
        {"the bot may not delete another post of its own", :delete, :missing_permissions,
         "Give my role Manage Threads there, which I need to pin, unpin, reopen or delete posts."},
        {"the bot may not retitle the post", :edit_post, :missing_permissions,
         "Give my role Manage Threads there, which I need to pin, unpin, reopen or delete posts."},
        {"another post got pinned meanwhile", :pin, :another_post_pinned,
         "Another post got pinned there while I set it up, so Discord would not pin mine."},
        {"Discord refuses for another reason", :edit_message, {:status, 500},
         "Discord refused, and the bot's log says why."}
      ] do
    test "replies that the forum is saved but its Start here post failed when #{label}" do
      outcome = {:start_here_failed, @forum_id, unquote(step), unquote(Macro.escape(refusal))}

      expected_reply =
        "<#1578694137836732426> is locked and saved as this server's forum, but I could not " <>
          "post or pin its Start here post. #{unquote(fix)} Running /setup again is safe and " <>
          "finishes it."

      assert ForumSetup.reply(outcome) == expected_reply
    end
  end

  # Someone can rename or delete the Start here tag between the lock and
  # posting; the forum is locked and saved by then, and a rerun puts the tag
  # back.
  test "replies that the forum is saved but lost its Start here tag, which a rerun puts back" do
    expected_reply =
      "<#1578694137836732426> is locked and saved as this server's forum, but I could not " <>
        "post or pin its Start here post. Someone renamed or deleted its Start here tag, " <>
        "which /setup puts back. Running /setup again is safe and finishes it."

    assert ForumSetup.reply({:start_here_tag_missing, @forum_id}) == expected_reply
  end
end
