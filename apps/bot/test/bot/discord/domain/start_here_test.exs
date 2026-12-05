defmodule Bot.Discord.Domain.StartHereTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Bitwise

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.StartHere

  @bot_user_id "1578564390074974320"
  @start_here_tag_id "1578694137836731007"
  @other_user_id "80351110224678912"
  @other_tag_id "1578694137836731001"

  # PINNED, the channel flag of the forum's pinned post.
  @pinned 1 <<< 1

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

    # The pinned one is the post members already see on top, so it stays.
    test "keeps the bot's pinned Start here post over its older ones" do
      older = post("1578694137836740001", @bot_user_id, 0)
      pinned = post("1578694137836740002", @bot_user_id, @pinned)

      expected = %{keep: pinned, delete: [older], unpin: []}

      assert StartHere.reconcile([older, pinned], @bot_user_id, @start_here_tag_id) == expected
    end

    # A snowflake grows with time, and one with more digits is newer even
    # when it sorts first as text.
    test "keeps the bot's oldest Start here post when none is pinned, comparing IDs as numbers" do
      newer = post("10000000000000000000", @bot_user_id, 0)
      oldest = post("9999999999999999999", @bot_user_id, 0)

      expected = %{keep: oldest, delete: [newer], unpin: []}

      assert StartHere.reconcile([newer, oldest], @bot_user_id, @start_here_tag_id) == expected
    end

    # Two setups of one forum at the same moment can each create a post,
    # so a rerun of /setup can find several posts of the bot's tagged Start
    # here, and deletes all but one; posts others own, or the bot's other
    # posts, are never the Start here post.
    property "keeps one Start here post of the bot's and deletes every other one, touching no other post" do
      check all posts <- forum_posts() do
        ours =
          Enum.filter(
            posts,
            &(&1.owner_id == @bot_user_id and @start_here_tag_id in &1.applied_tag_ids)
          )

        %{keep: keep, delete: delete} =
          StartHere.reconcile(posts, @bot_user_id, @start_here_tag_id)

        assert Enum.sort_by(List.wrap(keep) ++ delete, & &1.id) == Enum.sort_by(ours, & &1.id)
        assert length(List.wrap(keep)) == min(length(ours), 1)
      end
    end

    # The kept post is the one to end up pinned, so unpinning it would only
    # make the pin step undo it.
    property "never unpins the post it keeps" do
      check all posts <- forum_posts() do
        %{keep: keep, unpin: unpin} = StartHere.reconcile(posts, @bot_user_id, @start_here_tag_id)

        refute keep in unpin
      end
    end

    # A forum pins one post, and Discord refuses to pin a second, so the
    # pinned post of someone else, or of the bot's that is not the Start
    # here post, gets unpinned; it is never deleted.
    property "unpins every pinned post other than the one it keeps" do
      check all posts <- forum_posts() do
        %{keep: keep, unpin: unpin} = StartHere.reconcile(posts, @bot_user_id, @start_here_tag_id)

        left_pinned =
          for post <- posts, ForumPost.pinned?(post), post != keep, post not in unpin, do: post

        assert left_pinned == []
      end
    end

    # Once the posts to unpin are unpinned and the kept post, or the one
    # created when none is kept, is pinned, that post is the forum's only
    # pinned one.
    property "leaves only the Start here post pinned once applied" do
      check all posts <- forum_posts() do
        %{keep: keep, unpin: unpin} = StartHere.reconcile(posts, @bot_user_id, @start_here_tag_id)
        start_here_post = keep || :created_post

        still_pinned = for post <- posts, ForumPost.pinned?(post), post not in unpin, do: post
        pinned_after = Enum.uniq(still_pinned ++ [start_here_post])

        assert pinned_after == [start_here_post]
      end
    end

    # A post can be handed over twice with one ID, as two copies read at
    # different moments, say open then closed: they are one post, so the
    # kept post's other copies are neither deleted nor unpinned.
    property "never deletes or unpins a copy of the post it keeps" do
      check all posts <- forum_posts_with_closed_copies() do
        %{keep: keep, delete: delete, unpin: unpin} =
          StartHere.reconcile(posts, @bot_user_id, @start_here_tag_id)

        kept_id = keep && keep.id

        assert for(post <- delete ++ unpin, post.id == kept_id, do: post) == []
      end
    end
  end

  # A Start here post owned by `owner_id`, open, with `flags`.
  defp post(id, owner_id, flags) do
    %ForumPost{
      id: id,
      owner_id: owner_id,
      name: StartHere.title(),
      applied_tag_ids: [@start_here_tag_id],
      flags: flags,
      archived?: false,
      locked?: false
    }
  end

  # The posts of a forum: each owned by the bot or someone else, carrying
  # the Start here tag, another tag or both, closed or not, with distinct
  # snowflake IDs, and at most one pinned, as Discord allows.
  defp forum_posts do
    gen all ids <- uniq_list_of(integer(1_000..999_999_999_999_999_999), max_length: 8),
            shapes <- list_of(post_shape(), length: length(ids)),
            pinned_index <- integer(-1..max(length(ids) - 1, 0)) do
      for {{id, shape}, index} <- Enum.with_index(Enum.zip(ids, shapes)) do
        {owner_id, applied_tag_ids, archived?} = shape
        flags = if index == pinned_index and not archived?, do: @pinned, else: 0

        %ForumPost{
          id: Integer.to_string(id),
          owner_id: owner_id,
          name: StartHere.title(),
          applied_tag_ids: applied_tag_ids,
          flags: flags,
          archived?: archived?,
          locked?: false
        }
      end
    end
  end

  # The posts of a forum as above, plus a closed copy, with the same ID
  # and its pin cleared, of some of them.
  defp forum_posts_with_closed_copies do
    gen all posts <- forum_posts(),
            copied <- list_of(boolean(), length: length(posts)) do
      closed_copies =
        for {%ForumPost{} = post, true} <- Enum.zip(posts, copied),
            do: %ForumPost{post | flags: 0, archived?: true}

      posts ++ closed_copies
    end
  end

  defp post_shape do
    tuple({
      member_of([@bot_user_id, @other_user_id]),
      member_of([[@start_here_tag_id], [@other_tag_id], [@other_tag_id, @start_here_tag_id]]),
      boolean()
    })
  end
end
