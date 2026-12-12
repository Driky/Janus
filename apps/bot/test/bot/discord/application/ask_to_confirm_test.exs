defmodule Bot.Discord.Application.AskToConfirmTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.AskToConfirm
  alias Bot.Discord.Domain.ConfirmRequest
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.Forum
  alias Bot.Discord.Domain.ForumPost
  alias Bot.Discord.Domain.ForumTag
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.RosterParticipant

  setup :set_mox_private
  setup :verify_on_exit!

  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @event_version 7
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @scheduled_tag_id "1578694137836731003"
  @cancelled_tag_id "1578694137836731006"
  # When a run first claimed the request: five hours after the domain
  # event occurred, its Event frozen meanwhile, as members chatted in the
  # post. Nothing of the request can have been posted before it.
  @first_claimed_at ~U[2026-12-01 23:30:04Z]
  # A minute before the request was first claimed, as a message ID: a
  # resumed run reads the post from there on, past the chat before it.
  @lookup_after "1577466594328576000"
  @interested_user_id "80351110224678913"
  # The run's name in its claim, and how long the claim holds the request.
  @claimant "5b0f2d43-7c55-4a8e-9f5e-0c1d2e3f4a5b"
  @claim_lease 25_000
  # The confirm request of this domain event, as the server records it.
  @effect %{effect: "confirm_request", event_id: @event_id, event_version: @event_version}

  # The domain event's schedule, the one the event still has unless a
  # test says otherwise.
  @schedule %EventSchedule{
    starts_at: ~U[2026-12-12 18:00:00Z],
    ends_at: ~U[2026-12-12 21:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    tentative: false
  }

  # The post is drawn first, as for every handler of an event, which
  # makes it Scheduled, then the request is posted in it, asking those
  # Interested with a Discord account, never one Going, nor a web-only
  # Person, whom email will reach once it exists.
  test "draws the post, then asks those Interested with a Discord account to confirm in a reply" do
    test_pid = self()
    stub_draw(event(%{}))

    stub(Bot.ServerMock, :get_event_roster, fn @event_id ->
      {:ok,
       [
         participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10", @interested_user_id, "interested"),
         participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11", "80351110224678914", "going"),
         participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12", nil, "interested")
       ]}
    end)

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, @lookup_after -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message})
      :ok
    end)

    expected =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, [
        @interested_user_id
      ])

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert received_in_order(1) == Enum.map(expected, &{:posted, &1})
  end

  # The server records each confirm request: no run claimed this one
  # before, so none can have posted any of it, and the run posts it whole
  # without reading the post for it.
  test "posts the whole request, reading no message of the post, when the claim answers first" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])

    expect(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, @claim_lease ->
      {:ok, :first}
    end)

    expect(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message})
      :ok
    end)

    expected =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, [
        @interested_user_id
      ])

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert received_in_order(1) == Enum.map(expected, &{:posted, &1})
  end

  # Another run holds the request, its lease not over: a second bot of an
  # overlapping deploy, handling the same domain event live, may be
  # posting it right now. This run posts nothing and fails, so the Event
  # freezes and the server's retry finds the request completed, or
  # resumes it once that run's lease is over.
  test "posts nothing and fails when another run holds the claim" do
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub_claim(:held)

    assert AskToConfirm.run(ports(), request()) == {:error, {:claim_request, :held}}
  end

  # A run posted the whole request: a replay, however late, asks nobody,
  # and reads no message of the post for it.
  test "asks nobody, reading no message of the post, when the claim answers completed" do
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub_claim(:completed)

    assert AskToConfirm.run(ports(), request()) == {:ok, :asked_already}
  end

  # Once its last message is posted, the request is completed on the
  # server, so no later run, a replay or a second bot, posts any of it
  # again; before the event is read again, so that read failing cannot
  # leave it claimed.
  test "completes the request once its last message is posted, before reading the event again" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message ->
      send(test_pid, :posted)
      :ok
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn @effect ->
      send(test_pid, :completed)
      :ok
    end)

    # The drawing reads the event twice and the request once before it
    # posts: the fourth read is the one after.
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 3, do: send(test_pid, :read_again)
      {:ok, event(%{})}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert received_in_order(3) == [:posted, :completed, :read_again]
  end

  # Nobody to ask: those on the roster are all Going already, or have no
  # Discord account. No message is read nor posted.
  test "asks nobody, posting nothing, when nobody Interested has a Discord account" do
    stub_draw(event(%{}))

    stub(Bot.ServerMock, :get_event_roster, fn @event_id ->
      {:ok,
       [
         participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e11", "80351110224678914", "going"),
         participant("01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12", nil, "interested")
       ]}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, :nobody_to_ask}
  end

  # The domain event may be handled long after the date was set (a
  # replay, the retry of a frozen Event): an event cancelled since asks
  # nobody to confirm. Its post is drawn all the same, which closes and
  # locks it, as every handler of an event converges on its state.
  test "asks nobody, reading no roster, once the event is no longer scheduled" do
    test_pid = self()
    stub_draw(event(%{status: "cancelled"}))

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:not_scheduled, "cancelled"}}
    assert_received :closed_and_locked
  end

  # A later reschedule moved the date since, and asks for confirmations
  # itself: this request, for a date gone, asks nobody.
  test "asks nobody, reading no roster, once a later domain event moved the event's date" do
    moved = %{@schedule | starts_at: ~U[2026-12-19 18:00:00Z], ends_at: ~U[2026-12-19 21:00:00Z]}
    stub_draw(event(%{schedule: moved, schedule_event_version: @event_version + 1}))

    assert AskToConfirm.run(ports(), request()) == {:ok, :superseded}
  end

  # The request was left unfinished (a frozen Event, a bot down, a
  # replay) while the date moved away and back: a later domain event set
  # the date the event has, the same one, and asks for itself, so this
  # request asks nobody, lest everyone Interested be mentioned twice for
  # one date.
  test "asks nobody, reading no roster, once a later domain event set the event's date, the same one included" do
    stub_draw(event(%{schedule_event_version: @event_version + 2}))

    assert AskToConfirm.run(ports(), request()) == {:ok, :superseded}
  end

  # A replay of the same domain event (at least once delivery, the retry
  # of a frozen Event, a Janus admin's replay) never asks twice: the
  # bot's own request of this Event version is found in the post, read
  # from a minute before the request was first claimed, and everyone it asked
  # is asked already.
  test "asks nobody again on a replay that finds its request posted" do
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster([@interested_user_id])

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, @lookup_after ->
      {:ok, [posted_request([@interested_user_id], @event_version)]}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, :asked_already}
  end

  # A run posted the whole request and was stopped before it completed it
  # (killed at its timeout, its completion failed): the run that resumes
  # it finds it all posted, and completes it, so no later run looks again.
  test "completes a resumed request its lookup finds posted whole" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster([@interested_user_id])

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, @lookup_after ->
      {:ok, [posted_request([@interested_user_id], @event_version)]}
    end)

    expect(Bot.ServerMock, :complete_one_time_effect, fn @effect ->
      send(test_pid, :completed)
      :ok
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, :asked_already}
    assert_received :completed
  end

  # Discord gives at most 100 messages a page: a full page may have more
  # after it, read from its greatest ID on, until a page that is not full,
  # the end of the post. The request a first run posted after a long chat
  # (its Event frozen meanwhile) is found that way.
  test "reads the post on, a page at a time, past a full page, to find its request" do
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster([@interested_user_id])
    full_page = chat_page(1..100)
    last_of_page = "1578694137836760100"

    stub(Bot.ForumPostsMock, :read_messages_after, fn
      @post_id, @lookup_after ->
        {:ok, full_page}

      @post_id, ^last_of_page ->
        {:ok, [posted_request([@interested_user_id], @event_version, "1578694137836760101")]}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, :asked_already}
  end

  # The lookup is bounded: it reads at most 5 pages, the 500 messages
  # posted first after the domain event. Only a resumed request is looked
  # for, one a run claimed and may have posted part of before it stopped,
  # and that run posted seconds after the domain event, in the first page,
  # unless it was itself delayed while 500 messages were posted. Past the
  # bound the run cannot tell whom it asked, and asks everyone it did not
  # find asked: a mention twice is better than a request lost for good.
  test "asks everyone it did not find asked when 5 full pages of the post did not end its lookup" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster([@interested_user_id])

    first_page_after = "1578694137836760000"

    stub(Bot.ForumPostsMock, :read_messages_after, fn
      @post_id, @lookup_after ->
        send(test_pid, :read)
        {:ok, chat_page(1..100)}

      @post_id, after_id ->
        send(test_pid, :read)
        from = String.to_integer(after_id) - String.to_integer(first_page_after)
        {:ok, if(from < 1000, do: chat_page((from + 1)..(from + 100)), else: [])}
    end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message.mentions})
      :ok
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked_past_cut, 1}}

    assert received_in_order(6) ==
             List.duplicate(:read, 5) ++ [{:posted, [@interested_user_id]}]
  end

  # A step the server or Discord refuses fails the run with the step and
  # why, so the handler's failure freezes the Event and the server's
  # retry asks again: the request is posted once it can be.
  for {step, failing} <- [
        {:read_event, :event},
        {:read_roster, :roster},
        {:claim_request, :claim},
        {:read_messages, :messages},
        {:post_request, :post},
        {:complete_request, :complete}
      ] do
    test "fails with #{step} when that step is refused" do
      stub_draw(event(%{}))
      stub_claim({:resumed, @first_claimed_at})
      stub_roster([@interested_user_id])
      stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)
      stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)
      refuse(unquote(failing))

      assert AskToConfirm.run(ports(), request()) == {:error, {unquote(step), :rejected}}
    end
  end

  # The drawing of the post is critical on its own: no later domain event
  # redraws the tag, so a drawing that fails fails the run, before any
  # request, and the server's retry draws and asks again.
  test "fails with the drawing's failure, asking nobody, when the post cannot be drawn" do
    stub_draw(event(%{}))
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :missing_access} end)

    assert AskToConfirm.run(ports(), request()) == {:error, {:fetch_post, :missing_access}}
  end

  # Nothing to draw is nothing to ask in: a post a moderator deleted
  # (its status card gone), which no other post can replace, asks
  # nobody, and does not fail the run, since no retry could post in it.
  test "asks nobody, failing nothing, when a moderator deleted the post" do
    stub_draw(event(%{}))

    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message ->
      {:error, :unknown_message}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:post_gone, @post_id}}
  end

  # Discord closes a post that goes quiet, and refuses a message in it:
  # the post is reopened, its lock left as a moderator set it, and the
  # request posted once more.
  test "reopens a post Discord closed for quiet, then posts the request in it" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :post_message, 2, fn @post_id, _message ->
      send(test_pid, :post_tried)
      if Process.get(:reopened), do: :ok, else: {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      Process.put(:reopened, true)
      send(test_pid, :reopened)
      :ok
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert received_in_order(3) == [:post_tried, :reopened, :post_tried]
  end

  # A moderator deleted the post between its drawing and the request:
  # nobody can be asked in it, now or on a retry, so the run does not
  # fail.
  test "asks nobody, failing nothing, when a moderator deleted the post before the request" do
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message ->
      {:error, :unknown_channel}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:post_gone, @post_id}}
  end

  # A moderator deleted the post between its drawing and the lookup of a
  # resumed request: nobody can be asked in it, now or on a retry, so the
  # run does not fail, as when the posting meets it gone.
  test "asks nobody, failing nothing, when a moderator deleted the post before the lookup" do
    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster([@interested_user_id])

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, @lookup_after ->
      {:error, :unknown_channel}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:post_gone, @post_id}}
  end

  # A cancel racing the request: its run closed and locked the post
  # between this run's reads and its posting, which reopened it to post,
  # or will draw it after. The event is read again once the request is
  # posted, and the whole post of one cancelled since is drawn, which
  # closes and locks it, as every run that may reopen a post does.
  test "draws the whole post again, closing it, when the event was cancelled while the request was posted" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    # The drawing reads the event twice and the request once before it
    # posts: the cancel commits after.
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 3, do: {:ok, event(%{status: "cancelled"})}, else: {:ok, event(%{})}
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert_received :closed_and_locked
  end

  # Everyone is asked, and the request completed: a read of the event
  # afterwards that the server refuses only leaves unchecked whether a
  # cancel meanwhile needs the post closed again. The run keeps its
  # success, and hands why to the ports' `not_read_again`, for the caller
  # to warn.
  test "keeps its success, handing why on, when the event cannot be read again once everyone is asked" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    # The drawing reads the event twice and the request once before it
    # posts: the fourth read, after, is refused.
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 3, do: {:error, :rejected}, else: {:ok, event(%{})}
    end)

    not_read_again = fn reason -> send(test_pid, {:not_read_again, reason}) end

    assert AskToConfirm.run(ports(%{not_read_again: not_read_again}), request()) ==
             {:ok, {:asked, 1}}

    assert_received {:not_read_again, {:read_event, :rejected}}
  end

  # The read after a failure that may pass (the server away for a moment)
  # is tried once more, alone, the request being posted and completed:
  # an event cancelled meanwhile still gets its post closed again.
  test "reads the event once more after a failure that may pass, closing the post of one cancelled meanwhile" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    # The drawing reads the event twice and the request once before it
    # posts: the fourth read, after, fails for a moment, and the cancel
    # has committed by the fifth.
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)

      case reads do
        4 -> {:error, :unavailable}
        later when later > 4 -> {:ok, event(%{status: "cancelled"})}
        _before -> {:ok, event(%{})}
      end
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert_received :closed_and_locked
  end

  # A posting that failed for a moment leaves the retry to the run, which
  # tries the request once more, whole: the read of the event after it,
  # which may close the post of an event cancelled meanwhile, is tried
  # once, not retried, lest its retry spend the time the run's needs.
  test "reads the event once after a posting that failed for a moment, leaving the retry to the run" do
    test_pid = self()
    stub_draw(event(%{}))
    stub_roster([@interested_user_id])

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message ->
      answer =
        if Process.put(:posted, true), do: :ok, else: {:error, {:discord_unavailable, :timeout}}

      send(test_pid, {:posted, answer})
      answer
    end)

    # The drawing reads the event twice and the request once before it
    # posts: the fourth read, after the failed posting, fails for a moment.
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      answer = if reads == 4, do: {:error, :unavailable}, else: {:ok, event(%{})}
      send(test_pid, {:read, reads})
      answer
    end)

    expected_trace = [
      {:read, 1},
      {:read, 2},
      {:read, 3},
      {:posted, {:error, {:discord_unavailable, :timeout}}},
      {:read, 4},
      # The run's retry: the request read again, posted, then the event.
      {:read, 5},
      {:posted, :ok},
      {:read, 6},
      :nothing
    ]

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
    assert received_in_order(9) == expected_trace
  end

  # A failure that may pass (the server away for a moment) runs the
  # request once more, whole: it reads again whom it asked, so the retry
  # posts only what the first attempt did not.
  test "asks once more, whole, after a failure that may pass" do
    stub_draw(event(%{}))
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :post_message, fn @post_id, _message -> :ok end)

    stub(Bot.ServerMock, :get_event_roster, fn @event_id ->
      if Process.put(:roster_read, true),
        do:
          {:ok,
           [
             participant(
               "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10",
               @interested_user_id,
               "interested"
             )
           ]},
        else: {:error, :unavailable}
    end)

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 1}}
  end

  # More people Interested than one message's 2000 characters mention are
  # asked over several messages, each a whole request, all posted.
  test "asks a roster too long for one message over several, each posted" do
    test_pid = self()
    user_ids = for n <- 1..100, do: Integer.to_string(80_351_110_224_600_000 + n)
    stub_draw(event(%{}))
    stub_roster(user_ids)
    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message.mentions})
      :ok
    end)

    expected =
      for message <-
            ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, user_ids),
          do: {:posted, message.mentions}

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, 100}}
    assert length(expected) > 1
    assert received_in_order(length(expected)) == expected
  end

  # A run stopped between two messages of its request (the handler killed
  # at its timeout, a Discord failure on the second) left the first
  # posted: the replay finds whom it asked, and asks only the others.
  test "asks only those its request did not ask yet on a replay that finds part of it posted" do
    test_pid = self()
    user_ids = for n <- 1..100, do: Integer.to_string(80_351_110_224_600_000 + n)

    [first | _more] =
      ConfirmRequest.messages(:date_set, @event_id, @schedule, @event_version, user_ids)

    stub_draw(event(%{}))
    stub_claim({:resumed, @first_claimed_at})
    stub_roster(user_ids)

    stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, @lookup_after ->
      {:ok, [posted_request(first.mentions, @event_version)]}
    end)

    stub(Bot.ForumPostsMock, :post_message, fn @post_id, message ->
      send(test_pid, {:posted, message.mentions})
      :ok
    end)

    not_asked = user_ids -- first.mentions

    assert AskToConfirm.run(ports(), request()) == {:ok, {:asked, length(not_asked)}}

    assert Enum.flat_map(received_in_order(1), fn {:posted, mentions} -> mentions end) ==
             not_asked
  end

  # What the handler hands the use case of its EventScheduled.
  defp request do
    %{
      why: :date_set,
      event_id: @event_id,
      event_version: @event_version,
      schedule: %{
        starts_at: @schedule.starts_at,
        time_zone: @schedule.time_zone,
        duration_minutes: @schedule.duration_minutes
      }
    }
  end

  # The server answers `claim` to the run's claim of the request.
  defp stub_claim(claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, @claim_lease ->
      {:ok, claim}
    end)
  end

  # The roster: the Discord users `user_ids`, all Interested.
  defp stub_roster(user_ids) do
    stub(Bot.ServerMock, :get_event_roster, fn @event_id ->
      {:ok,
       for {user_id, index} <- Enum.with_index(user_ids) do
         participant(
           "01937f2c-6a1b-7c3d-8e4f-#{1_000_000_000_000 + index}",
           user_id,
           "interested"
         )
       end}
    end)
  end

  # A message of the bot's confirm request of `event_version` asking
  # `user_ids`, as Discord gives it back once posted.
  defp posted_request(user_ids, event_version, id \\ "1578694137836760001") do
    [message] = ConfirmRequest.messages(:date_set, @event_id, @schedule, event_version, user_ids)
    %PostMessage{id: id, own?: true, content: message.content, footer: message.embed.footer}
  end

  # A page of members' messages, numbered `numbers` after the lookup's
  # start, in the order Discord gives a page: newest first.
  defp chat_page(numbers) do
    for number <- Enum.reverse(Enum.to_list(numbers)) do
      %PostMessage{
        id: Integer.to_string(1_578_694_137_836_760_000 + number),
        own?: false,
        content: "See you there",
        footer: nil
      }
    end
  end

  # The step a test has refused, once the drawing of the post is done: the
  # read of the event after the drawing's own two reads, the roster's,
  # the messages' or the posting.
  defp refuse(:event) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      reads = Process.get(:event_reads, 0) + 1
      Process.put(:event_reads, reads)
      if reads > 2, do: {:error, :rejected}, else: {:ok, event(%{})}
    end)
  end

  defp refuse(:roster),
    do: stub(Bot.ServerMock, :get_event_roster, fn @event_id -> {:error, :rejected} end)

  defp refuse(:claim) do
    stub(Bot.ServerMock, :claim_one_time_effect, fn @effect, @claimant, @claim_lease ->
      {:error, :rejected}
    end)
  end

  defp refuse(:messages),
    do: stub(Bot.ForumPostsMock, :read_messages_after, fn @post_id, _ -> {:error, :rejected} end)

  defp refuse(:complete),
    do: stub(Bot.ServerMock, :complete_one_time_effect, fn @effect -> {:error, :rejected} end)

  defp refuse(:post),
    do: stub(Bot.ForumPostsMock, :post_message, fn @post_id, _ -> {:error, :rejected} end)

  defp participant(person_id, discord_user_id, status),
    do: %RosterParticipant{
      person_id: person_id,
      display_name: "Bea",
      discord_user_id: discord_user_id,
      status: status
    }

  # Every read of the event gives `event`, and the drawing of its recorded
  # post, open and already titled and tagged, goes through.
  defp stub_draw(event) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event} end)
    stub_claim(:first)
    stub(Bot.ServerMock, :complete_one_time_effect, fn @effect -> :ok end)
    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, post()} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    stub(Bot.ForumPostsMock, :edit_post, fn @post_id, _title, _tag_ids -> :ok end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, [post()]} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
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
        claimant: @claimant,
        claim_lease: @claim_lease,
        drawn: fn _outcome -> :ok end,
        not_read_again: fn _failure -> :ok end
      },
      changes
    )
  end

  # A scheduled event whose date the domain event of the request set,
  # with its post recorded, with `changes`.
  defp event(changes) do
    struct!(
      %Event{
        event_id: @event_id,
        title: "Picnic by the lake",
        description: "Bring something to share.",
        status: "scheduled",
        mode: :call_for_interest,
        schedule: @schedule,
        schedule_event_version: @event_version,
        discord_server_id: @guild_id,
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: @post_id},
        organizers: []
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
        }
      ],
      flags: 16
    }
  end

  # The event's post, open, titled and tagged as the event is.
  defp post do
    %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@scheduled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }
  end
end
