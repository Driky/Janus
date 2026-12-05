defmodule Bot.Discord.Domain.StartHereTest do
  use ExUnit.Case, async: true

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StartHere

  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"

  # Discord keeps the custom IDs on the pinned post, and a click hands back
  # only that: the stories that draft an event and open the to-do list
  # route exactly these actions, so this pins them.
  test "the post's buttons are New event and My to-do list, with the custom IDs new_event and my_to_do_list" do
    expected_buttons = [{"New event", "new_event"}, {"My to-do list", "my_to_do_list"}]

    buttons =
      for button <- StartHere.message().buttons,
          do: {button.label, ButtonId.encode(button.button_id)}

    assert buttons == expected_buttons
  end

  test "the post is titled Start here and says what its buttons do, privately" do
    expected_title = "Start here"

    expected_content =
      "Plan an event with the people in this server. New event starts one; My to-do list " <>
        "shows what is waiting on you: votes, answers, tasks and payments. Only you see " <>
        "what these buttons open."

    assert {StartHere.title(), StartHere.message().content} == {expected_title, expected_content}
  end

  describe "the reconciliation of the forum's posts" do
    test "creates the post when the forum holds no post of the bot's" do
      expected = %{keep: nil, delete: [], unpin: []}

      assert StartHere.reconcile([], @bot_user_id, @start_here_tag_id) == expected
    end
  end
end
