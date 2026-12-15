defmodule Bot.Discord.Application.UpdateStatusCardTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.UpdateStatusCard
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.StatusCard

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @picking_a_date_tag_id "1578694137836731002"
  @scheduled_tag_id "1578694137836731003"
  @cancelled_tag_id "1578694137836731006"
  @done_tag_id "1578694137836731005"

  # A change to the roster changes only the counts on the card: the title
  # and the tag follow the event's title and status, and duplicates arise
  # only where a post is created. Any other Discord call fails the test,
  # since the mocks have no other expectation.
  test "edits the status card of the post recorded, with no other Discord request" do
    recorded = event(%{interested_count: 3})
    expected_message = %{embed: StatusCard.card(recorded)}
    test_pid = self()

    # Read again once the card is edited, as every update does: a server
    # call, not a Discord request.
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, recorded} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:edited, message})
      :ok
    end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert_received {:edited, ^expected_message}
  end

  # The post the EventPublished handler should have drawn is not recorded
  # yet (that run failed, or was killed before recording it): the whole
  # post is drawn, which finds it or creates it, as it would be without
  # the update.
  test "draws the whole post when the event has no post recorded, creating it" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      send(test_pid, :created)
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id ->
      {:ok, event(%{})}
    end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert_received :created
  end

  # A change to the place of a draft read by a bot behind on the stream,
  # once the draft is published and before publishing's handler drew its
  # post: that handler draws it, so the update leaves it, making no
  # Discord request (the mocks expect none) and reading the event once.
  test "leaves an event with no post recorded to publishing when told to, drawing nothing" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)

    assert UpdateStatusCard.run(ports(), @event_id, :leave) == {:ok, :no_post_recorded}
  end

  # A roster change can land after the cancel, when its handler ran last
  # or the stream was replayed. The card edit alone would leave the post
  # reopened (the edit-reopen-edit path), so a cancelled event's post is
  # drawn whole instead, which closes and locks it again once redrawn.
  test "draws the whole post of a cancelled event, so that it ends closed and locked" do
    cancelled = event(%{status: "cancelled"})

    closed = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: cancelled.title,
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: true,
      locked?: true
    }

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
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

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert received_in_order(3) == [:reopened, :card_redrawn, :closed_and_locked]
  end

  # A change to the place or the roster can land after the archiving, as
  # after a cancel: a done event's post is drawn whole too, so it ends
  # closed and locked.
  test "draws the whole post of a done event, so that it ends closed and locked" do
    done = event(%{status: "done"})

    closed = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: done.title,
      applied_tag_ids: [@done_tag_id],
      flags: 0,
      archived?: true,
      locked?: true
    }

    test_pid = self()

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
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

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert received_in_order(3) == [:reopened, :card_redrawn, :closed_and_locked]
  end

  # A draft, or an event no longer there: a reader acting for no Person
  # sees neither, and there is no card to update.
  test "updates nothing for an event the server does not show a reader acting for no Person" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :not_published}
  end

  # A refusal that will not pass, such as a permission the bot lacks, is
  # not tried again: the caller logs it with what fixes it.
  test "fails at once, with the step and why, when Discord refuses the edit for good" do
    refusal = :missing_permissions

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> {:error, refusal} end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) ==
             {:error, {:edit_status_card, refusal}}
  end

  # A moderator deleted the post, or its status card, which can never be
  # edited again. The reference is first writer wins, so no other post
  # can be recorded: the caller logs it, as the drawing of the post does.
  for {label, refusal} <- [
        {"the post", :unknown_channel},
        {"the status card", :unknown_message}
      ] do
    test "reports the post gone when Discord no longer has #{label}, creating none" do
      expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
        {:error, unquote(refusal)}
      end)

      assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, {:post_gone, @post_id}}
    end
  end

  # Discord closes a post that goes quiet and refuses to edit a message in
  # it. The refusal, not a read of the post first, has it reopened, its
  # lock left as a moderator set it: reopen_post would clear the lock.
  test "reopens a post Discord closed when the edit is refused for it, leaving its lock, and edits again" do
    test_pid = self()

    # Read again once the post is reopened, still not cancelled.
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
      :ok
    end)

    expect(Bot.ForumPostsMock, :reopen_post, 0, fn _post_id -> :ok end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert_received :reopened
  end

  # A post closed again between the reopen and the edit, by a moderator
  # or another writer: the update fails rather than reopen it in a loop,
  # and the next change to the roster tries again.
  test "fails with the edit's step when Discord refuses the edit again once the post is reopened" do
    # Read again once the post is reopened, still not cancelled.
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, 2, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) ==
             {:error, {:edit_status_card, :post_closed}}
  end

  # The update read the event before the cancel committed; the cancel's
  # run then closed and locked the post, so the edit was refused, and the
  # update reopened it. Whatever its edit then answered, the event read
  # again says it is cancelled: its whole post is drawn, which closes and
  # locks it again, so a roster change never leaves it open.
  for {label, second_answer} <- [
        {"edited", :ok},
        {"refused again", {:error, :post_closed}},
        {"with its status card gone", {:error, :unknown_message}}
      ] do
    test "draws the whole post of an event cancelled since it read it once it reopened the post, #{label}" do
      stale = event(%{})
      cancelled = %{stale | status: "cancelled"}

      reopened = %ForumPost{
        id: @post_id,
        owner_id: @bot_user_id,
        name: stale.title,
        applied_tag_ids: [@scheduled_tag_id],
        flags: 0,
        archived?: false,
        locked?: true
      }

      expected_last_card = %{embed: StatusCard.card(cancelled)}
      test_pid = self()

      expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
      stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
      stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
      stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
      stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)
      stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
        {:error, :post_closed}
      end)

      expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
        unquote(second_answer)
      end)

      expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
        send(test_pid, {:card_redrawn, message})
        :ok
      end)

      expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
        send(test_pid, :closed_and_locked)
        :ok
      end)

      assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
      assert received_in_order(2) == [{:card_redrawn, expected_last_card}, :closed_and_locked]
    end
  end

  # The update read the event before the cancel committed, found the post
  # still open, and its edit landed after the cancel's run edited the card
  # and before that run closed the post: the post would end closed and
  # locked under the old status card. The event read again once the edit
  # is done says it is cancelled: its whole post is drawn, which reopens
  # the post the cancel's run closed, redraws it as cancelled, and closes
  # and locks it again.
  test "draws the whole post of an event cancelled since it read it once it edited the card of the open post" do
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}

    closed_by_cancel = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: true,
      locked?: true
    }

    expected_last_card = %{embed: StatusCard.card(cancelled)}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed_by_cancel} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert received_in_order(2) == [{:card_redrawn, expected_last_card}, :closed_and_locked]
  end

  # The same race with the archiving: the update read the event took
  # place and its edit of the open post landed after the archiving's run
  # edited the card and before that run closed the post. The event read
  # again is done: its whole post is drawn, closed and locked again.
  test "draws the whole post of an event done since it read it once it edited the card of the open post" do
    stale = event(%{status: "took_place"})
    done = %{stale | status: "done"}

    closed_by_archiving = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@done_tag_id],
      flags: 0,
      archived?: true,
      locked?: true
    }

    expected_last_card = %{embed: StatusCard.card(done)}
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, done} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed_by_archiving} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, message ->
      send(test_pid, {:card_redrawn, message})
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert received_in_order(2) == [{:card_redrawn, expected_last_card}, :closed_and_locked]
  end

  # The update read the event before its date poll closed, or before its
  # date was set, and its edit landed after the run that drew the change
  # edited the card: the card would ask for votes the server refuses, and
  # no later domain event is sure to redraw it. The event read again tells,
  # and its whole post is drawn as it is now.
  for {label, change} <- [
        {"whose date poll closed", :poll_closed},
        {"whose date poll another replaced", :poll_replaced},
        {"whose date was set", :date_set}
      ] do
    test "draws the whole post of an event #{label} since it read it, once it edited the card" do
      stale = picking_a_date(date_poll())
      current = changed(stale, unquote(change))

      post = %ForumPost{
        id: @post_id,
        owner_id: @bot_user_id,
        name: stale.title,
        applied_tag_ids: [@picking_a_date_tag_id],
        flags: 0,
        archived?: false,
        locked?: false
      }

      expected_cards = [
        {:card_drawn, %{embed: StatusCard.card(stale)}},
        {:card_drawn, %{embed: StatusCard.card(current)}}
      ]

      test_pid = self()

      expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
      stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, current} end)
      stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
      stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
      stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
      stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
      stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post} end)
      stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)

      expect(Bot.ForumPostsMock, :edit_first_message, 2, fn @post_id, message ->
        send(test_pid, {:card_drawn, message})
        :ok
      end)

      assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
      assert received_in_order(2) == expected_cards
    end
  end

  # The read after the reopen is what tells the update the event was
  # cancelled since it first read it: refused for good, the update fails
  # with it, and the next change to the roster, or Refresh, repairs the
  # post.
  test "fails with the read's step when the server refuses the read after it reopened the post" do
    reason = :rejected

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, reason} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:error, {:read_event, reason}}
  end

  # The server away for a moment when the update reads the event after
  # the reopen: the update runs again, whole, reads the event cancelled
  # since, and so hands it to the drawing of its whole post, which closes
  # and locks it.
  test "runs again when the read after the reopen fails for a moment, drawing the whole post of an event cancelled since" do
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}

    reopened = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: stale.title,
      applied_tag_ids: [@scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: true
    }

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> :ok end)
    expect(Bot.ForumPostsMock, :edit_first_message, 2, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert_received :closed_and_locked
  end

  test "fails with the reopen's step when Discord refuses to reopen the post it closed" do
    refusal = :missing_permissions

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> {:error, refusal} end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:error, {:reopen_post, refusal}}
  end

  # A moderator deleted the post between the refused edit and the reopen:
  # gone, as when the edit itself finds it gone, not a failure.
  test "reports the post gone when Discord no longer has the post it would reopen" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id -> {:error, :unknown_channel} end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, {:post_gone, @post_id}}
  end

  # As a drawing of the post does: a failure that may pass runs the update
  # again once, whole, the event read again.
  test "runs again once when Discord failed for a moment" do
    unavailable = {:discord_unavailable, :timeout}

    expect(Bot.ServerMock, :get_event, 4, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, unavailable}
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
  end

  test "runs again once when the server could not be reached" do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)
    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)
    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
  end

  # The first read failed for a moment; the retry reads the event and
  # finds no post recorded (its publishing run failed): it hands over to
  # the drawing of the whole post, as a first attempt would.
  test "draws the whole post when its retry finds the event with no post recorded" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      send(test_pid, :created)
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:ok, :drawn}
    assert_received :created
  end

  # The status card edits kill an update at their timeout, the deadline:
  # a retry that could not finish by then is not started, so the failure
  # logged says what stopped it rather than that it was killed.
  test "does not run again when too little time is left before its deadline for another attempt" do
    unavailable = {:discord_unavailable, :timeout}
    deadline = System.monotonic_time(:millisecond) + 1_000
    attempt_time = 5_000

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, event(%{})} end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, unavailable}
    end)

    assert UpdateStatusCard.run(
             ports(%{deadline: deadline, attempt_time: attempt_time}),
             @event_id,
             :draw
           ) ==
             {:error, {:no_time_to_retry, {:edit_status_card, unavailable}}}
  end

  test "fails at once, with the step and why, when the server refuses to read the event" do
    reason = :rejected

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, reason} end)

    assert UpdateStatusCard.run(ports(), @event_id, :draw) == {:error, {:read_event, reason}}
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
        attempt_time: 0
      },
      changes
    )
  end

  # An event picking a date with `poll` as its current date poll.
  defp picking_a_date(poll),
    do:
      event(%{
        status: "picking_a_date",
        mode: :call_for_interest,
        schedule: nil,
        date_poll: poll
      })

  defp changed(event, :poll_closed), do: %{event | date_poll: %{date_poll() | status: "closed"}}

  defp changed(event, :poll_replaced),
    do: %{
      event
      | date_poll: %{date_poll() | date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd09"}
    }

  defp changed(_event, :date_set), do: event(%{mode: :call_for_interest})

  # An open date poll, as the server gives it with its event.
  defp date_poll do
    %DatePoll{
      date_poll_id: "0193f1a2-7b3c-7def-8123-456789abcd01",
      status: "open",
      deadline_at: ~U[2026-12-09 16:00:00Z],
      duration_minutes: 180,
      time_zone: "Europe/Paris",
      bump_every_day: false,
      options: [
        %{
          option_id: "0193f1a2-7b3c-7def-8123-456789abcd02",
          starts_at: ~U[2026-12-12 18:00:00Z],
          yes_count: 1,
          if_needed_count: 0
        }
      ],
      leader: {:clear_leader, "0193f1a2-7b3c-7def-8123-456789abcd02"}
    }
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
          id: @picking_a_date_tag_id,
          name: "Picking a date",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        },
        %ForumTag{
          id: @scheduled_tag_id,
          name: "Scheduled",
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
        },
        %ForumTag{
          id: @cancelled_tag_id,
          name: "Cancelled",
          moderated: true,
          emoji_id: nil,
          emoji_name: nil
        }
      ],
      flags: 16
    }
  end
end
