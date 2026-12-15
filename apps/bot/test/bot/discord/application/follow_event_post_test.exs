defmodule Bot.Discord.Application.FollowEventPostTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.FollowEventPost
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PersonalEventView

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"
  @discord_user_id "80351110224678913"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @scheduled_tag_id "1578694137836731003"
  @cancelled_tag_id "1578694137836731006"
  @done_tag_id "1578694137836731005"

  # The Person is on the event's roster, Interested, unless a test says
  # otherwise.
  setup do
    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(%{}),
         participation_status: "interested",
         roster: []
       }}
    end)

    # Not a member of the post's thread yet, so the follow edits it.
    stub(Bot.ForumPostsMock, :member_of_post, fn _post_id, _user_id -> {:ok, :not_member} end)

    :ok
  end

  # The follow-system-line spike's finding: a resolved mention in a message
  # the bot edits makes the person follow the post, and they still follow
  # it once the mention is edited away; no message is added, the post is
  # not bumped, and an edit notifies nobody. Only the status card's text is
  # edited, never its embed or buttons. Any other Discord call fails the
  # test, since the mocks have no other expectation.
  test "makes the Person follow the post by mentioning them in the status card's text, then editing the mention away" do
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    cleared = %{content: "", mentions: []}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}
    assert received_in_order(2) == [{:text_edited, mention}, {:text_edited, cleared}]
  end

  # A Person already a member of the post's thread follows it: the two
  # edits of the status card's text would change nothing, and a burst of
  # Going clicks on a confirm request would spend the post's edits on
  # them. One read of the thread's member, on another rate limit than
  # the post's edits, spares them. Any edit fails the test, since the
  # mock has no expectation for it.
  test "edits nothing for a Person already a member of the post" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :member_of_post, fn @post_id, @discord_user_id ->
      {:ok, :member}
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :follows_already}
  end

  # The read of the thread's member is an economy, not a check the follow
  # relies on: refused, the follow mentions the Person as if they were not
  # a member.
  test "mentions the Person when Discord refuses to say whether they are a member of the post" do
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    cleared = %{content: "", mentions: []}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :member_of_post, fn @post_id, @discord_user_id ->
      {:error, {:discord_unavailable, :timeout}}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}
    assert received_in_order(2) == [{:text_edited, mention}, {:text_edited, cleared}]
  end

  # A draft, or an event no longer there: a reader acting for no Person
  # sees neither, and it has no post to follow. A domain event replayed
  # long after it was recorded can find the event gone.
  test "follows nothing for an event the server does not show a reader acting for no Person" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :not_published}
  end

  # A cancelled event's post is closed and locked; reopening it so someone
  # follows an event that is off would be wrong. Interest declared before
  # the cancel is handled after it when its stream message is retried, as
  # the head of a frozen Event, or replayed. The post is read, one Discord
  # request, to check it is closed and locked, and nothing else is done.
  test "follows nothing, writing to no post, for a cancelled event whose post is closed and locked" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil ->
      {:ok, event(%{status: "cancelled"})}
    end)

    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post(%{archived?: true})} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :cancelled}
  end

  # An earlier run of the follow may have reopened the post the cancel's
  # run closed and locked, and failed before it could read the event
  # again (with a second bot of an overlapping deploy having handled the
  # cancel already): the post found open has its whole post drawn, which
  # closes and locks it again.
  test "closes and locks the post of a cancelled event when it finds it open" do
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post(%{archived?: false})} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :cancelled}
    assert_received :closed_and_locked
  end

  # A done event takes no more interest, and its post, like a cancelled
  # one's, ends closed and locked for good: nothing is followed, and the
  # post is read, one Discord request, to check it is still closed.
  test "follows nothing, writing to no post, for a done event whose post is closed and locked" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "done"})} end)

    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post(%{archived?: true})} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :no_longer_open}
  end

  # An earlier follow may have reopened the post the archiving's run
  # closed and locked, and stopped before it could close it again: the
  # post found open has its whole post drawn, which closes and locks it,
  # as for a cancelled event.
  test "closes and locks the post of a done event when it finds it open" do
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "done"})} end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post(%{archived?: false})} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, [@done_tag_id] -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :no_longer_open}
    assert_received :closed_and_locked
  end

  # The follow read the event while it was scheduled, and the
  # archiving's run closed the post since, so the mention was
  # refused and the follow reopened it. The event read again once the
  # edits are done says it is done: its whole post is drawn, which closes
  # and locks it again, so a follow never leaves a done event's post open.
  test "draws the whole post of an event done since it read it once the Person follows, closing and locking it" do
    stale = event(%{})
    done = %{stale | status: "done"}

    reopened = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@done_tag_id],
      flags: 0,
      archived?: false,
      locked?: true
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      send(test_pid, :card_redrawn)
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}

    assert [_mention, {:text_edited, %{content: ""}}, :card_redrawn, :closed_and_locked] =
             received_in_order(4)
  end

  # A merge of two Persons will leave one gone, while the domain events
  # recorded before it keep its PersonId: there is nobody to follow.
  test "follows nothing, touching no post, when no Person has the PersonId" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id -> {:error, :not_found} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :no_person}
  end

  # A web-only Person, who signs in by email, has no Discord account to
  # mention: there is nothing to follow in Discord.
  test "follows nothing, touching no post, for a Person with no Discord account" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id -> {:ok, nil} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :no_discord_account}
  end

  # The post the EventPublished handler should have drawn is not recorded
  # (that run failed, or was killed before recording it). Every handler
  # for an event makes sure its post exists: the whole post is drawn,
  # which finds it or creates it, and the Person then follows it.
  test "draws the whole post of an event with no post recorded, then makes the Person follow it" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      send(test_pid, :created)
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}
    assert received_in_order(2) == [:created, {:text_edited, mention}]
  end

  # Discord closes a post that goes quiet and refuses to edit a message in
  # it (50083). The refusal, not a read of the post first, has it
  # reopened, its lock left as a moderator set it: reopen_post would clear
  # the lock.
  test "reopens a post Discord closed when the mention is refused for it, leaving its lock, and mentions again" do
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    cleared = %{content: "", mentions: []}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, ^mention ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}

    assert received_in_order(3) == [
             :reopened,
             {:text_edited, mention},
             {:text_edited, cleared}
           ]
  end

  # A refusal that will not pass, such as a permission the bot lacks: the
  # Person does not follow the post, and the critical handler's failure
  # freezes the Event until the follow can be done.
  test "fails with the mention's step when Discord refuses the mention for good" do
    refusal = :missing_permissions

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, refusal}
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:error, {:mention, refusal}}
  end

  # A post closed again between the reopen and the mention, by a moderator
  # or another writer: the follow fails rather than reopen it in a loop.
  test "fails with the mention's step when Discord refuses the mention again once the post is reopened" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:error, {:mention, :post_closed}}
  end

  test "fails with the reopen's step when Discord refuses to reopen the post it closed" do
    refusal = :missing_permissions

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> {:error, refusal} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:error, {:reopen_post, refusal}}
  end

  # A moderator deleted the post, or its status card, which can never be
  # edited again, and the reference is first writer wins, so no other post
  # can be recorded: nobody can follow the post, now or on a retry. The
  # follow reports it, as drawing the post and updating its card do, and
  # does not fail, which would hold the event back for nothing.
  for {label, refusal} <- [
        {"the post", :unknown_channel},
        {"the status card", :unknown_message}
      ] do
    test "reports the post gone when Discord no longer has #{label}" do
      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

      stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
        {:ok, @discord_user_id}
      end)

      expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
        {:error, unquote(refusal)}
      end)

      assert FollowEventPost.run(ports(), @event_id, @person_id) ==
               {:ok, {:post_gone, @post_id}}
    end
  end

  # A moderator deleted the post between the refused mention and the
  # reopen: gone, as when the mention itself finds it gone.
  test "reports the post gone when Discord no longer has the post it would reopen" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> {:error, :unknown_channel} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:ok, {:post_gone, @post_id}}
  end

  # The Person follows from the mention on, so a refused clearing does not
  # undo it, and the Event is not frozen over it: the status card redraw
  # of the RosterChanged recorded after InterestDeclared sends an empty
  # text, which clears the mention. The caller logs what was left.
  test "reports the mention left on the card when Discord refuses to edit it away, the Person following" do
    refusal = {:discord_unavailable, :timeout}
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    cleared = %{content: "", mentions: []}

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, ^mention -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, ^cleared ->
      {:error, refusal}
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:ok, {:mention_left, @post_id, refusal}}
  end

  test "fails with the read's step when the server refuses to read the event" do
    reason = :rejected

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, reason} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:error, {:read_event, reason}}
  end

  test "fails with the read's step when the server refuses to read the Person's Discord account" do
    reason = :rejected

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ServerMock, :get_person_discord_account, fn @person_id -> {:error, reason} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:error, {:read_discord_account, reason}}
  end

  # As a drawing of the post and an update of its card do: a failure that
  # may pass runs the follow again once, whole, every step being
  # idempotent.
  test "runs again once when Discord failed for a moment" do
    unavailable = {:discord_unavailable, :timeout}

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, unavailable}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, _text -> :ok end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}
  end

  # The follow read the event before the cancel committed; the cancel's
  # run then closed and locked the post, so the mention was refused, and
  # the follow reopened it (or its edits landed on the open post after the
  # cancel's run drew it). The event read again once the edits are done
  # says it is cancelled: its whole post is drawn, which closes and locks
  # it again, so a follow never leaves a cancelled event's post open.
  test "draws the whole post of an event cancelled since it read it once the Person follows, closing and locking it" do
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}

    reopened = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: false,
      locked?: true
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      send(test_pid, :card_redrawn)
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}

    assert [_mention, {:text_edited, %{content: ""}}, :card_redrawn, :closed_and_locked] =
             received_in_order(4)
  end

  # The read once the edits are done is what tells the follow the event
  # was cancelled since it first read it: refused for good, the follow
  # fails with it rather than leave a post the follow may have reopened.
  test "fails with the read's step when the server refuses the read once the Person follows" do
    reason = :rejected

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, reason} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, _text -> :ok end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:error, {:read_event, reason}}
  end

  # The post is not recorded and cannot be drawn, here since someone
  # renamed or deleted the status's tag, which /setup puts back: there is
  # no post to follow, and the follow fails with the drawing's failure.
  test "fails with the drawing's failure when the post of an event with no post recorded cannot be drawn" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    forum_without_tags = %{forum() | available_tags: []}

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum_without_tags} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:error, {:tag_missing, "Scheduled"}}
  end

  # The follow may have reopened the post the cancel's run closed: a
  # drawing that cannot close it again fails the follow, so the critical
  # handler's failure freezes the Event, and its retry, or the
  # EventCancelled held behind it, draws the post again.
  test "fails with the drawing's failure when the post of an event cancelled since cannot be drawn again" do
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}
    refusal = :missing_permissions

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, _text -> :ok end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, refusal} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:error, {:fetch_post, refusal}}
  end

  # The Person follows already, and an event no reader acting for no
  # Person sees any more has no post left to close: the follow stands.
  test "keeps the follow when the event is no longer shown once the Person follows" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, _text -> :ok end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}
  end

  # The drawing records the post it draws, so the event read after it
  # names the post. Should the server still name none, the follow fails
  # with a reason rather than draw again, and the frozen event's retry
  # tries the whole follow once more.
  test "fails, saying no post is recorded, when the event still names none once its post is drawn" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:error, :post_not_recorded}
  end

  # The stream kills a handler at its timeout, the deadline, maybe between
  # the mention and its clearing: an attempt starts only with an attempt's
  # time left, as a drawing of the post does. Any server or Discord call
  # fails the test, since the mocks have no expectation.
  test "does not start when too little time is left before its deadline for an attempt" do
    deadline = System.monotonic_time(:millisecond) + 1_000
    attempt_time = 5_000

    assert FollowEventPost.run(
             ports(%{deadline: deadline, attempt_time: attempt_time}),
             @event_id,
             @person_id
           ) == {:error, :no_time_to_follow}
  end

  # Drawing a post with none recorded can spend most of the handler's
  # time, slowed by Discord's rate limits, here 300 milliseconds: the
  # follow after it starts only with an attempt's time left, rather than
  # be killed between the mention and its clearing.
  test "does not follow once drawing the post left too little time before its deadline" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    attempt_time = 1_000
    deadline = System.monotonic_time(:millisecond) + attempt_time + 200
    slow_create = 300

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      Process.sleep(slow_create)
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)

    assert FollowEventPost.run(
             ports(%{deadline: deadline, attempt_time: attempt_time}),
             @event_id,
             @person_id
           ) == {:error, :no_time_to_follow}
  end

  # A retry that could not finish by the deadline is not started, so the
  # failure logged says what stopped the follow rather than that it was
  # killed.
  test "does not run again when too little time is left before its deadline for another attempt" do
    unavailable = {:discord_unavailable, :timeout}
    attempt_time = 1_000
    retry_delay = 1_000
    deadline = System.monotonic_time(:millisecond) + attempt_time + 500

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, unavailable}
    end)

    assert FollowEventPost.run(
             ports(%{deadline: deadline, attempt_time: attempt_time, retry_delay: retry_delay}),
             @event_id,
             @person_id
           ) == {:error, {:no_time_to_retry, {:mention, unavailable}}}
  end

  # A late replay, or the retry of a frozen event hours later, can find the
  # event past the point where it takes interest, its post likely closed
  # for quiet long ago: declaring interest is refused then, so the follow
  # it led to is not done either, reopening nothing.
  for status <- ["took_place", "settling_up"] do
    test "follows nothing, touching no post, for an event that is #{status} and takes no more interest" do
      expect(Bot.ServerMock, :get_event, fn @event_id, nil ->
        {:ok, event(%{status: unquote(status)})}
      end)

      assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :no_longer_open}
    end
  end

  # A late replay, or the retry of a frozen event, can come after the
  # Person left the roster: following its post is for those on it, so
  # nothing is followed.
  test "follows nothing, touching no post, for a Person no longer on the event's roster" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(%{}),
         participation_status: nil,
         roster: []
       }}
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :not_on_roster}
  end

  # A Declined participant answered Can't make it and is off the roster,
  # which the server names `declined`: a replay of their InterestDeclared
  # from before they declined follows nothing.
  test "follows nothing, touching no post, for a Person who declined since" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(%{}),
         participation_status: "declined",
         roster: []
       }}
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :not_on_roster}
  end

  # Going, which the server names `going`, is on the roster: a Person who
  # confirmed attendance after declaring interest still follows the post
  # when their InterestDeclared is handled late.
  test "makes a Person who is Going since follow the post" do
    mention = %{content: "<@#{@discord_user_id}>", mentions: [@discord_user_id]}
    cleared = %{content: "", mentions: []}
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(%{}),
         participation_status: "going",
         roster: []
       }}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, 2, fn @post_id, text ->
      send(test_pid, {:text_edited, text})
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :followed}
    assert received_in_order(2) == [{:text_edited, mention}, {:text_edited, cleared}]
  end

  test "fails with the read's step when the server refuses to read the Person's participation" do
    reason = :rejected

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    expect(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:error, reason}
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:error, {:read_participation, reason}}
  end

  # The follow read the event before the cancel committed; the cancel's
  # run closed and locked the post, the follow reopened it on the refused
  # mention, and Discord refused the mention again. The follow fails, but
  # not before it read the event again: cancelled since, its whole post is
  # drawn, which closes and locks it again, and there is nothing left to
  # follow, so the event is not held back.
  test "closes and locks again the post it reopened when the mention then fails on an event cancelled since" do
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}
    refusal = :missing_permissions

    reopened = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: false,
      locked?: true
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, refusal}
    end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :cancelled}
    assert_received :closed_and_locked
  end

  # The follow reopened the post, the mention failed for a moment and so
  # did the read that would have said the event was cancelled since. The
  # retry reads it cancelled: it remembers the post was reopened, so it
  # draws the whole post, which closes and locks it again, rather than
  # leave it open.
  test "closes and locks again the post the first attempt reopened when its retry finds the event cancelled since" do
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}
    unavailable = {:discord_unavailable, :timeout}

    reopened = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: false,
      locked?: true
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text ->
      {:error, unavailable}
    end)

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :cancelled}
    assert_received :closed_and_locked
  end

  # A cancelled event whose post was never recorded has none the follow
  # could have reopened: nothing to read or close; the EventCancelled
  # handler draws it. Any Discord call fails the test.
  test "follows nothing, touching no post, for a cancelled event with no post recorded" do
    unrecorded =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}
      })

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :cancelled}
  end

  # The read that says whether a cancelled event's post is still closed
  # and locked: refused, the follow, which did not reopen the post, does
  # not hold the event back over it (closing a cancelled event's post is
  # the EventCancelled handler's job, which logs and moves on). It
  # reports why, for the caller to warn of.
  test "reports the post of a cancelled event not closed when Discord refuses to read it" do
    refusal = :missing_access

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, refusal} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:ok, {:cancelled_post_not_closed, @post_id, {:read_post, refusal}}}
  end

  # A post a moderator deleted is left gone, as anywhere else: there is
  # nothing to close, and the Person follows nothing because of the
  # cancel, which is all there is to say.
  test "follows nothing when Discord no longer has the post of a cancelled event" do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) == {:ok, :cancelled}
  end

  # The post found open on a cancelled event, which this run did not
  # reopen, cannot be drawn closed, here since someone renamed the
  # Cancelled tag: the follow does not hold the event back over it, and
  # reports why, for the caller to warn of.
  test "reports the post of a cancelled event not closed when it finds it open and cannot draw it" do
    forum_without_tags = %{forum() | available_tags: []}

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum_without_tags} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post(%{archived?: false})} end)
    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id -> :ok end)

    assert FollowEventPost.run(ports(), @event_id, @person_id) ==
             {:ok, {:cancelled_post_not_closed, @post_id, {:tag_missing, "Cancelled"}}}
  end

  # A drawing the follow hands over can end with something only the log
  # can say (duplicates left, a sweep stopped, a post gone): its outcome
  # goes to the ports' `drawn`, which the caller logs as it logs any
  # drawing's.
  test "hands the outcome of each drawing it runs to the ports' drawn" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    expected_outcome = :drawn
    test_pid = self()

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account, fn @person_id ->
      {:ok, @discord_user_id}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tags, _message ->
      {:ok, @post_id}
    end)

    stub(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)
    stub(Bot.ForumPostsMock, :edit_first_message_text, fn @post_id, _text -> :ok end)

    drawn = fn outcome -> send(test_pid, {:drawn, outcome}) end

    assert FollowEventPost.run(ports(%{drawn: drawn}), @event_id, @person_id) == {:ok, :followed}
    assert_received {:drawn, ^expected_outcome}
  end

  # The ports of a run: the mocks, a retry at once, and an attempt given
  # no time, with a deadline a minute away, with `changes`.
  defp ports(changes \\ %{}) do
    Map.merge(
      %{
        server: Bot.ServerMock,
        forums: Bot.ForumsMock,
        posts: Bot.ForumPostsMock,
        retry_delay: 0,
        deadline: System.monotonic_time(:millisecond) + 60_000,
        attempt_time: 0,
        drawn: fn _outcome -> :ok end
      },
      changes
    )
  end

  # A scheduled event whose post is recorded, with `changes`.
  defp event(changes) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "scheduled",
        mode: :fixed_date,
        schedule: %EventSchedule{
          starts_at: ~U[2026-12-12 18:00:00Z],
          ends_at: ~U[2026-12-12 21:00:00Z],
          time_zone: "Europe/Paris",
          duration_minutes: 180
        },
        discord_server_id: @guild_id,
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
        organizers: [
          %EventOrganizer{
            person_id: "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f",
            display_name: "Ada",
            discord_user_id: "80351110224678912"
          }
        ]
      },
      changes
    )
  end

  defp forum do
    %Forum{
      id: @forum_id,
      guild_id: @guild_id,
      permission_overwrites: [],
      available_tags: [
        %ForumTag{
          id: @scheduled_tag_id,
          name: "Scheduled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @cancelled_tag_id,
          name: "Cancelled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @done_tag_id,
          name: "Done",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end

  # The post of a cancelled event, locked, with `changes`.
  defp post(changes) do
    struct!(
      %ForumPost{
        id: @post_id,
        owner_id: @bot_user_id,
        name: "Picnic by the lake",
        applied_tag_ids: [@cancelled_tag_id],
        flags: 0,
        archived?: true,
        locked?: true
      },
      changes
    )
  end
end
