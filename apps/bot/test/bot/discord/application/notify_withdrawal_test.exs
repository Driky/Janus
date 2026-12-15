defmodule Bot.Discord.Application.NotifyWithdrawalTest do
  use ExUnit.Case, async: true

  import Bot.Test.Mailbox
  import Mox

  alias Bot.Discord.Application.NotifyWithdrawal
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

  @envelope_id "0193f1a2-7b3c-7def-8123-456789abcd01"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e10"
  @discord_user_id "80351110224678913"
  @organizer_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @organizer_discord_user_id "80351110224678912"
  @guild_id "1100000000000000001"
  @forum_id "1578694137836732426"
  @post_id "1578694137836750001"
  @bot_user_id "1578564390074974320"
  @scheduled_tag_id "1578694137836731003"
  @cancelled_tag_id "1578694137836731006"
  # The snowflake of a minute before the domain event (see
  # Bot.Discord.Domain.WithdrawalNotice.search_from/1).
  @search_from "1320598918551044096"

  # The event is scheduled with its post recorded, the participant
  # Withdrawn with a Discord account, unless a test says otherwise.
  setup do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)

    stub(Bot.ServerMock, :get_person_discord_account_and_name, fn @person_id ->
      {:ok, %{discord_user_id: @discord_user_id, display_name: "Bea"}}
    end)

    stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
      {:ok,
       %PersonalEventView{
         person_id: @person_id,
         event: event(%{}),
         participation_status: "withdrawn",
         roster: []
       }}
    end)

    stub(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
    :ok
  end

  # The organizers are told by a mention in the event post: the notice's
  # text mentions them, resolving them alone, and its embed names the
  # participant and carries the notice marker. The post holds no notice
  # of this domain event yet.
  test "posts the notice in the event's post when none is posted yet" do
    expected_notice = %{
      content: "<@#{@organizer_discord_user_id}>",
      mentions: [@organizer_discord_user_id],
      embed: %{
        description: "<@#{@discord_user_id}> withdrew from this event.",
        footer: "Withdrawal #{@envelope_id}"
      }
    }

    posted_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    test_pid = self()

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, notice ->
      send(test_pid, {:posted, notice})
      :ok
    end)

    # The search after posting finds the one notice, and deletes nothing.
    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [posted_notice]}
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:posted, ^expected_notice}
  end

  # A replay of the domain event, a retry of the frozen Event, or a second
  # bot during a deploy: the bot's notice of this domain event is in the
  # post already, so nothing is posted again.
  test "posts nothing when the post holds the bot's notice of this domain event already" do
    notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    # Once for the search, once for the sweep, which finds it alone.
    expect(Bot.PostMessagesMock, :list_messages_after, 2, fn @post_id, @search_from ->
      {:ok, [notice]}
    end)

    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:already_posted, []}}
  end

  # Two bots of an overlapping deploy both searched before either posted,
  # and both posted. Once posted, the run searches the post again and
  # keeps the oldest notice of the domain event, the lowest snowflake,
  # deleting the others, so every run that ends leaves the same one. It
  # cannot tell its own notice from the other bot's, and needs not: the
  # newer is deleted whichever run posted it. The last of the two to post
  # sees both, since its search follows its own post.
  test "deletes the newer of two notices of the domain event found once it posted" do
    older_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1320598918551044101"}
    newer_notice_id = newer_notice.id
    test_pid = self()

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [older_notice, newer_notice]}
    end)

    expect(Bot.PostMessagesMock, :delete_message, fn @post_id, message_id ->
      send(test_pid, {:deleted, message_id})
      :ok
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:deleted, ^newer_notice_id}
  end

  # Discord lists no order the sweep relies on, and a newer snowflake may
  # have a digit more than an older one: the notice kept is the oldest by
  # number, whichever comes first in the listing and whichever sorts
  # first as text.
  test "deletes the newer of two notices, by number, when it is listed first and is a digit longer" do
    older_notice = %{
      id: "999999999999999999",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1000000000000000000"}
    newer_notice_id = newer_notice.id
    test_pid = self()

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [newer_notice, older_notice]}
    end)

    expect(Bot.PostMessagesMock, :delete_message, fn @post_id, message_id ->
      send(test_pid, {:deleted, message_id})
      :ok
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:deleted, ^newer_notice_id}
  end

  # A duplicate exists only when two runs searched before either posted,
  # and each run posts within its handler timeout of its start: a
  # duplicate follows the oldest notice by less than the handler timeout.
  # So the sweep ends at the first message created more than that after
  # the oldest notice it saw, by snowflake time, and reads no further
  # page, rather than read a busy post to its end.
  test "ends the sweep at a message created more than the handler timeout after the oldest notice, reading no further page" do
    handler_timeout = 15_000
    notice_id = 1_320_598_918_551_044_100

    notice = %{
      id: Integer.to_string(notice_id),
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    within_window =
      for n <- 1..98 do
        %{id: Integer.to_string(notice_id + n), author_id: "901", footer: nil}
      end

    beyond_window = %{
      id: Integer.to_string(notice_id + Bitwise.bsl(handler_timeout + 1, 22)),
      author_id: "901",
      footer: nil
    }

    full_page = [notice | within_window] ++ [beyond_window]
    test_pid = self()

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, full_page}
    end)

    swept = fn outcome -> send(test_pid, {:swept, outcome}) end
    timed = ports(%{handler_timeout: handler_timeout, swept: swept})

    assert NotifyWithdrawal.run(timed, @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:swept, :swept}
  end

  # The window takes in a duplicate created the whole handler timeout
  # after the oldest notice, the latest an overlapping run can post: it
  # is deleted, though the page ends past the window.
  test "deletes a duplicate created the handler timeout after the oldest notice" do
    handler_timeout = 15_000
    notice_id = 1_320_598_918_551_044_100

    notice = %{
      id: Integer.to_string(notice_id),
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    duplicate = %{notice | id: Integer.to_string(notice_id + Bitwise.bsl(handler_timeout, 22))}

    beyond_window = %{
      id: Integer.to_string(notice_id + Bitwise.bsl(handler_timeout + 1, 22)),
      author_id: "901",
      footer: nil
    }

    duplicate_id = duplicate.id
    test_pid = self()

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [notice, duplicate, beyond_window]}
    end)

    expect(Bot.PostMessagesMock, :delete_message, fn @post_id, message_id ->
      send(test_pid, {:deleted, message_id})
      :ok
    end)

    timed = ports(%{handler_timeout: handler_timeout})

    assert NotifyWithdrawal.run(timed, @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:deleted, ^duplicate_id}
  end

  # A run that finds a notice posted already may meet a second one, from
  # a bot of an overlapping deploy whose search came before either post:
  # it sweeps as a run that posted does, keeping the oldest.
  test "deletes the newer of two notices of the domain event when it finds one posted already" do
    older_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1320598918551044101"}
    newer_notice_id = newer_notice.id
    test_pid = self()

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [older_notice]}
    end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [older_notice, newer_notice]}
    end)

    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :delete_message, fn @post_id, message_id ->
      send(test_pid, {:deleted, message_id})
      :ok
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:already_posted, []}}

    assert_received {:deleted, ^newer_notice_id}
  end

  # The notice is posted: a duplicate Discord refuses to delete does not
  # fail the run, which would freeze the Event for a retry that posts
  # nothing new. It is handed to the ports' `swept`, for the caller to
  # warn of, naming the post and the message.
  test "reports a duplicate Discord refused to delete, without failing" do
    older_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1320598918551044101"}
    expected_sweep = {:duplicates_left, @post_id, [{newer_notice.id, :missing_permissions}]}
    test_pid = self()
    swept = fn outcome -> send(test_pid, {:swept, outcome}) end

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [older_notice, newer_notice]}
    end)

    expect(Bot.PostMessagesMock, :delete_message, fn @post_id, _message_id ->
      {:error, :missing_permissions}
    end)

    assert NotifyWithdrawal.run(ports(%{swept: swept}), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:swept, ^expected_sweep}
  end

  # Both runs of an overlapping deploy may sweep at once and delete the
  # same duplicate: the one whose delete comes second hears from Discord
  # that the message is gone, which is what it wanted, so nothing is left.
  test "counts a duplicate another run's sweep deleted first as deleted" do
    older_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1320598918551044101"}
    test_pid = self()
    swept = fn outcome -> send(test_pid, {:swept, outcome}) end

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:ok, [older_notice, newer_notice]}
    end)

    expect(Bot.PostMessagesMock, :delete_message, fn @post_id, _message_id ->
      {:error, :unknown_message}
    end)

    assert NotifyWithdrawal.run(ports(%{swept: swept}), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:swept, :swept}
  end

  # The notice is posted: a sweep Discord refuses to list for, or that
  # runs out of time, does not fail the run either, which would freeze
  # the Event for a retry that posts nothing new. It is handed to the
  # ports' `swept`, for the caller to warn of. The run's clock is a
  # counter here, which the slow first page moves on.
  for {label, arrangement, expected_stop} <- [
        {"Discord refuses to list the post's messages", :sweep_refused,
         {:read_messages, :missing_access}},
        {"too little time is left to read a page", :sweep_out_of_time, {:search_out_of_time, 0}}
      ] do
    test "reports a sweep that stopped, without failing, when #{label}" do
      clock = start_supervised!({Agent, fn -> 0 end})
      expected_sweep = {:sweep_stopped, @post_id, :posted, unquote(Macro.escape(expected_stop))}
      test_pid = self()

      timed =
        ports(%{
          clock: fn -> Agent.get(clock, & &1) end,
          deadline: 1000,
          attempt_time: 500,
          swept: fn outcome -> send(test_pid, {:swept, outcome}) end
        })

      arrange({unquote(arrangement), clock})
      expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

      assert NotifyWithdrawal.run(timed, @envelope_id, @event_id, @person_id) ==
               {:ok, {:posted, []}}

      assert_received {:swept, ^expected_sweep}
    end
  end

  # A delete Nostrum holds for a rate limit could run the handler past its
  # timeout, and the stream would kill it, freezing the Event: each
  # duplicate is deleted only with an attempt's time left, and one left
  # for want of it is handed to the ports' `swept`, not failed. The run's
  # clock is a counter here, which the sweep's slow page moves on.
  test "deletes no duplicate, reporting it left, when too little time is left to delete it" do
    clock = start_supervised!({Agent, fn -> 0 end})
    slow_page = 600

    older_notice = %{
      id: "1320598918551044100",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    newer_notice = %{older_notice | id: "1320598918551044101"}
    expected_sweep = {:duplicates_left, @post_id, [{newer_notice.id, :no_time_to_delete}]}
    test_pid = self()

    timed =
      ports(%{
        clock: fn -> Agent.get(clock, & &1) end,
        deadline: 1000,
        attempt_time: 500,
        swept: fn outcome -> send(test_pid, {:swept, outcome}) end
      })

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      Agent.update(clock, &(&1 + slow_page))
      {:ok, [older_notice, newer_notice]}
    end)

    expect(Bot.PostMessagesMock, :delete_message, 0, fn _post_id, _message_id -> :ok end)

    assert NotifyWithdrawal.run(timed, @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received {:swept, ^expected_sweep}
  end

  defp arrange({:sweep_refused, _clock}) do
    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      {:error, :missing_access}
    end)
  end

  defp arrange({:sweep_out_of_time, clock}) do
    slow_page = 600

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      Agent.update(clock, &(&1 + slow_page))
      {:ok, []}
    end)
  end

  # A busy post holds more messages since the domain event than a page
  # gives: a full page of 100 may not be the last, so the search pages on
  # from its newest message, until a page shorter than 100.
  test "pages forward from the newest message of a full page, finding the notice on a later page" do
    full_page =
      for n <- 1..100 do
        %{id: Integer.to_string(1_320_598_918_551_044_100 + n), author_id: "901", footer: nil}
      end

    newest_of_full_page = "1320598918551044200"

    notice = %{
      id: "1320598918551044201",
      author_id: @bot_user_id,
      footer: "Withdrawal #{@envelope_id}"
    }

    # The search, then the sweep, page the same way.
    stub(Bot.PostMessagesMock, :list_messages_after, fn
      @post_id, @search_from -> {:ok, full_page}
      @post_id, ^newest_of_full_page -> {:ok, [notice]}
    end)

    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:already_posted, []}}
  end

  # A page shorter than 100 is the last, even when it holds messages: the
  # search ends there, the notice not found, and posts it.
  test "posts the notice once when a full page and then a shorter one hold no notice" do
    full_page =
      for n <- 1..100 do
        %{id: Integer.to_string(1_320_598_918_551_044_100 + n), author_id: "901", footer: nil}
      end

    newest_of_full_page = "1320598918551044200"

    short_page =
      for n <- 1..3 do
        %{id: Integer.to_string(1_320_598_918_551_044_200 + n), author_id: "901", footer: nil}
      end

    stub(Bot.PostMessagesMock, :list_messages_after, fn
      @post_id, @search_from -> {:ok, full_page}
      @post_id, ^newest_of_full_page -> {:ok, short_page}
    end)

    expect(Bot.PostMessagesMock, :create_message, 1, fn @post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}
  end

  # The domain event may be handled long after the click, by a replay or
  # by the server's retry of a frozen Event, hours later: the notice is
  # posted only while it still makes sense. A draft or a gone event has
  # no post; an event that took place or is settling up takes no more
  # withdrawals, and its post was likely closed for quiet; a Person gone
  # (a merge will leave one gone) cannot be named; and a participant who
  # came back since by clicking Interested is no news to the organizers.
  # Nothing is read in the post, and nothing posted.
  for {label, arrangement, expected_outcome} <- [
        {"the event is not one a reader acting for no Person sees", :event_not_found,
         :not_published},
        {"the event took place", :took_place, :no_longer_open},
        {"the event is settling up", :settling_up, :no_longer_open},
        {"no Person has the PersonId any more", :person_gone, :no_person},
        {"the participant came back since", :came_back, :not_withdrawn},
        {"the participant's view of the event is gone", :view_not_found, :not_published}
      ] do
    test "posts nothing when #{label}" do
      arrange(unquote(arrangement))

      expect(Bot.PostMessagesMock, :list_messages_after, 0, fn _post_id, _after_id ->
        {:ok, []}
      end)

      expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

      assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
               {:ok, unquote(expected_outcome)}
    end
  end

  # The only organizer withdrew: a notice would mention nobody, notify
  # nobody and only add a line to the post, so nothing is posted, nor
  # read. An organizer with no Discord account is given back for the log.
  test "posts nothing, reading nothing in the post, when no organizer is left to mention" do
    web_only_id = "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e12"

    organizers = [
      %EventOrganizer{
        person_id: @person_id,
        display_name: "Bea",
        discord_user_id: @discord_user_id
      },
      %EventOrganizer{person_id: web_only_id, display_name: "Cy", discord_user_id: nil}
    ]

    stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
      {:ok, event(%{organizers: organizers})}
    end)

    expect(Bot.PostMessagesMock, :list_messages_after, 0, fn _post_id, _after_id -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:nobody_to_mention, [web_only_id]}}
  end

  # A moderator deleted the post: the reference is first writer wins, so
  # no other post can be recorded, and nobody can read a notice there, now
  # or on a retry. The run reports it rather than fail.
  for {label, arrangement} <- [
        {"reading its messages", :listing_finds_post_gone},
        {"posting the notice", :posting_finds_post_gone}
      ] do
    test "reports the post gone, posting nothing, when Discord says so on #{label}" do
      arrange(unquote(arrangement))

      assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
               {:ok, {:post_gone, @post_id}}
    end
  end

  defp arrange(:listing_finds_post_gone) do
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
      {:error, :unknown_channel}
    end)

    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)
  end

  defp arrange(:posting_finds_post_gone) do
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      {:error, :unknown_channel}
    end)
  end

  # A failure a retry could repair fails the run with the step and why:
  # the handler fails, which freezes the Event, and the server retries it
  # until the notice is posted. A refusal that may not pass is not tried
  # again within the run.
  for {label, arrangement, expected_failure} <- [
        {"the server refuses to read the event", :event_rejected, {:read_event, :rejected}},
        {"the server refuses to read the participant's name", :naming_rejected,
         {:read_person, :rejected}},
        {"the server refuses to read the participant's status", :view_rejected,
         {:read_participation, :rejected}},
        {"Discord refuses to list the post's messages", :listing_refused,
         {:read_messages, :missing_access}},
        {"Discord refuses to post the notice", :posting_refused,
         {:post_notice, :missing_permissions}}
      ] do
    test "fails with the step and why when #{label}" do
      arrange(unquote(arrangement))

      assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
               {:error, unquote(expected_failure)}
    end
  end

  defp arrange(:event_rejected),
    do: stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :rejected} end)

  defp arrange(:naming_rejected),
    do:
      stub(Bot.ServerMock, :get_person_discord_account_and_name, fn @person_id ->
        {:error, :rejected}
      end)

  defp arrange(:view_rejected),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:error, :rejected}
      end)

  defp arrange(:listing_refused),
    do:
      stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id ->
        {:error, :missing_access}
      end)

  defp arrange(:posting_refused) do
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      {:error, :missing_permissions}
    end)
  end

  # A failure that may pass (the server away for a moment, the bot still
  # connecting to Discord) runs the whole notice once more: every step
  # is idempotent, the search for a notice posted already included.
  for {label, arrangement} <- [
        {"the server is away for a moment", :server_away_once},
        {"the bot is still connecting to Discord", :bot_user_unknown_once}
      ] do
    test "runs once more and posts the notice when #{label}" do
      arrange(unquote(arrangement))
      stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)
      expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

      assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
               {:ok, {:posted, []}}
    end
  end

  defp arrange(:server_away_once) do
    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :unavailable} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
  end

  defp arrange(:bot_user_unknown_once) do
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:error, :bot_user_unknown} end)
    expect(Bot.ForumsMock, :bot_user_id, fn -> {:ok, @bot_user_id} end)
  end

  # The stream kills the handler at its timeout: an attempt that could
  # not finish within it starts not at all, and the run fails, which
  # freezes the Event, the server retrying it.
  test "starts no attempt, reading nothing, when less than an attempt's time is left before its deadline" do
    out_of_time = ports(%{deadline: System.monotonic_time(:millisecond), attempt_time: 500})
    expect(Bot.ServerMock, :get_event, 0, fn _event_id, _person_id -> {:ok, event(%{})} end)

    assert NotifyWithdrawal.run(out_of_time, @envelope_id, @event_id, @person_id) ==
             {:error, :no_time_to_notify}
  end

  # Each page of the post's messages is read only with an attempt's time
  # left: Discord slow to answer a page, as when Nostrum waits out a rate
  # limit, leaves too little time to read the next and post the notice,
  # and the run fails, the server retrying the frozen Event, saying how
  # many pages it read, so a post too busy to search in time shows in the
  # log. The run's clock is a counter here, which the slow page moves on.
  test "fails out of time with the pages it read, posting nothing, when too little time is left to read the next page" do
    clock = start_supervised!({Agent, fn -> 0 end})
    slow_page = 600

    short_of_time =
      ports(%{clock: fn -> Agent.get(clock, & &1) end, deadline: 1000, attempt_time: 500})

    full_page =
      for n <- 1..100 do
        %{id: Integer.to_string(1_320_598_918_551_044_100 + n), author_id: "901", footer: nil}
      end

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      Agent.update(clock, &(&1 + slow_page))
      {:ok, full_page}
    end)

    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(short_of_time, @envelope_id, @event_id, @person_id) ==
             {:error, {:search_out_of_time, 1}}
  end

  # The post the EventPublished handler should have drawn is not recorded
  # (that run failed, or was killed before recording it). Every handler
  # for an event makes sure its post exists: the whole post is drawn,
  # which finds it or creates it and records it, how it ended handed to
  # the caller for its log, and the notice then posted in it.
  test "draws the whole post of an event with no post recorded, then posts the notice in it" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})
    test_pid = self()
    drawn = fn outcome -> send(test_pid, {:drawn, outcome}) end

    expect(Bot.ServerMock, :get_event, 2, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{})} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      send(test_pid, :created)
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      send(test_pid, :posted)
      :ok
    end)

    assert NotifyWithdrawal.run(ports(%{drawn: drawn}), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received :created
    assert_received {:drawn, :drawn}
    assert_received :posted
  end

  # Discord refuses a message in a post it closed for quiet, or one a
  # moderator locked (50083): the post is reopened, its lock left as a
  # moderator set it, and the notice posted once more.
  test "reopens a closed post when Discord refuses the notice for it, leaving its lock, and posts once more" do
    test_pid = self()

    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      {:error, :post_closed}
    end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      send(test_pid, :reopened)
      :ok
    end)

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      send(test_pid, :posted)
      :ok
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received :reopened
    assert_received :posted
  end

  # The run read the event before a cancel committed; the cancel's run
  # closed and locked the post, which the reopen opened again, or the
  # notice landed after the cancel's run drew the post and before it
  # closed it. The event read again once the notice is posted says it is
  # cancelled: its whole post is drawn, which closes and locks it again,
  # so a notice never leaves a cancelled event's post open.
  test "draws the whole post of an event cancelled since it read it once the notice is posted, closing and locking it" do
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
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      send(test_pid, :posted)
      :ok
    end)

    expect(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert received_in_order(2) == [:posted, :closed_and_locked]
  end

  # Closing the post of an event cancelled since can fail the run, while
  # the sweep never does: the event is read again, and the post closed,
  # before the sweep reads a page, so a sweep that uses up the time
  # leaves the closing its own. The run's clock is a counter here, which
  # the sweep's slow page moves on.
  test "closes the post of an event cancelled since before the sweep, which would use up the time" do
    clock = start_supervised!({Agent, fn -> 0 end})
    slow_page = 600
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

    timed =
      ports(%{clock: fn -> Agent.get(clock, & &1) end, deadline: 1000, attempt_time: 500})

    test_pid = self()

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)
    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)
    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> :ok end)

    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from ->
      Agent.update(clock, &(&1 + slow_page))
      {:ok, []}
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    assert NotifyWithdrawal.run(timed, @envelope_id, @event_id, @person_id) ==
             {:ok, {:posted, []}}

    assert_received :closed_and_locked
  end

  # The notice is posted, so the retry of the frozen event finds it and
  # tells nobody again: all it does is close the cancelled event's post.
  # The run fails with a reason of its own, not the drawing's out of
  # time, which the retry repairs by drawing the post and telling the
  # organizers. The run's clock is a counter here, which the slow post of
  # the notice moves on.
  test "fails, saying no time was left to close it, when the post of an event cancelled since cannot be drawn in time" do
    clock = start_supervised!({Agent, fn -> 0 end})
    slow_post = 600
    stale = event(%{})
    cancelled = %{stale | status: "cancelled"}

    timed =
      ports(%{clock: fn -> Agent.get(clock, & &1) end, deadline: 1000, attempt_time: 500})

    expect(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, stale} end)
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, cancelled} end)
    expect(Bot.PostMessagesMock, :list_messages_after, fn @post_id, @search_from -> {:ok, []} end)

    expect(Bot.PostMessagesMock, :create_message, fn @post_id, _notice ->
      Agent.update(clock, &(&1 + slow_post))
      :ok
    end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, 0, fn _post_id -> :ok end)

    assert NotifyWithdrawal.run(timed, @envelope_id, @event_id, @person_id) ==
             {:error, :no_time_to_close}
  end

  # A cancelled event is off and a done one over for good: their post is
  # closed and locked, and reopening it to tell the organizers would be
  # wrong. The post is read, one Discord request, to check it is still
  # closed and locked, and nothing is posted.
  for {status, expected_outcome} <- [{"cancelled", :cancelled}, {"done", :no_longer_open}] do
    test "posts nothing, writing to no post, for a #{status} event whose post is closed and locked" do
      closed = %ForumPost{
        id: @post_id,
        owner_id: @bot_user_id,
        name: "Picnic by the lake",
        applied_tag_ids: [@cancelled_tag_id],
        flags: 0,
        archived?: true,
        locked?: true
      }

      stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
        {:ok, event(%{status: unquote(status)})}
      end)

      expect(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, closed} end)

      expect(Bot.PostMessagesMock, :list_messages_after, 0, fn _post_id, _after_id ->
        {:ok, []}
      end)

      expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

      assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
               {:ok, unquote(expected_outcome)}
    end
  end

  # An earlier run may have reopened the post to post its notice, and
  # failed before it could read the event again, cancelled meanwhile: the
  # post found open has its whole post drawn, which closes and locks it.
  test "closes and locks the post of a cancelled event when it finds it open, posting nothing" do
    test_pid = self()

    reopened = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: false,
      locked?: true
    }

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, reopened} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    expect(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      send(test_pid, :closed_and_locked)
      :ok
    end)

    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:ok, :cancelled}

    assert_received :closed_and_locked
  end

  # Closing a cancelled event's post is the EventCancelled handler's job,
  # which logs and moves on: a run that finds nothing to close, or cannot
  # read or close a post it did not reopen, does not hold the Event back.
  # It reports a post it may have left open, for the caller to warn of.
  for {label, arrangement, expected_outcome} <- [
        {"it has no post recorded", :cancelled_without_post, :cancelled},
        {"its post is gone", :cancelled_post_gone, :cancelled},
        {"Discord refuses to read its post", :cancelled_post_unread,
         {:cancelled_post_not_closed, "1578694137836750001", {:read_post, :missing_access}}},
        {"its open post cannot be drawn again", :cancelled_post_not_drawn,
         {:cancelled_post_not_closed, "1578694137836750001",
          {:close_and_lock_post, :missing_permissions}}}
      ] do
    test "posts nothing and does not fail for a cancelled event when #{label}" do
      arrange(unquote(arrangement))
      expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

      assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
               {:ok, unquote(Macro.escape(expected_outcome))}
    end
  end

  defp arrange(:cancelled_without_post) do
    unrecorded =
      event(%{
        status: "cancelled",
        forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}
      })

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)
    expect(Bot.ForumPostsMock, :fetch_post, 0, fn _post_id -> {:error, :unknown_channel} end)
  end

  defp arrange(:cancelled_post_gone) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :unknown_channel} end)
  end

  defp arrange(:cancelled_post_unread) do
    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:error, :missing_access} end)
  end

  defp arrange(:cancelled_post_not_drawn) do
    open = %ForumPost{
      id: @post_id,
      owner_id: @bot_user_id,
      name: "Picnic by the lake",
      applied_tag_ids: [@cancelled_tag_id],
      flags: 0,
      archived?: false,
      locked?: false
    }

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, event(%{status: "cancelled"})} end)

    stub(Bot.ForumPostsMock, :fetch_post, fn @post_id -> {:ok, open} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :edit_first_message, fn @post_id, _message -> :ok end)

    stub(Bot.ForumPostsMock, :close_and_lock_post, fn @post_id ->
      {:error, :missing_permissions}
    end)
  end

  # A post Discord closed that it then refuses to reopen fails the run
  # rather than reopen it again: the server's retry of the frozen Event
  # tries once more.
  test "fails with the reopen's refusal when Discord refuses to reopen the closed post" do
    stub(Bot.PostMessagesMock, :list_messages_after, fn @post_id, _after_id -> {:ok, []} end)

    stub(Bot.PostMessagesMock, :create_message, fn @post_id, _notice -> {:error, :post_closed} end)

    expect(Bot.ForumPostsMock, :reopen_closed_post, fn @post_id ->
      {:error, :missing_permissions}
    end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:error, {:reopen_post, :missing_permissions}}
  end

  # The drawing records the post it draws, so the event read after it
  # names the post. Should the server still name none, the run fails with
  # a reason rather than draw again, and the frozen Event's retry tries
  # the whole notice once more.
  test "fails, saying no post is recorded, when the event still names none once its post is drawn" do
    unrecorded = event(%{forum_post: %EventForumPost{forum_channel_id: @forum_id, post_id: nil}})

    stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:ok, unrecorded} end)
    stub(Bot.ForumsMock, :fetch_forum, fn @forum_id -> {:ok, forum()} end)
    stub(Bot.ForumPostsMock, :list_open_posts, fn @guild_id, @forum_id -> {:ok, []} end)
    stub(Bot.ForumPostsMock, :list_recent_closed_posts, fn @forum_id -> {:ok, []} end)

    expect(Bot.ForumPostsMock, :create_post, fn @forum_id, _title, _tag_ids, _message ->
      {:ok, @post_id}
    end)

    expect(Bot.ServerMock, :record_forum_post, fn @event_id, @post_id -> {:ok, event(%{})} end)
    expect(Bot.PostMessagesMock, :create_message, 0, fn _post_id, _notice -> :ok end)

    assert NotifyWithdrawal.run(ports(), @envelope_id, @event_id, @person_id) ==
             {:error, :post_not_recorded}
  end

  defp arrange(:event_not_found),
    do: stub(Bot.ServerMock, :get_event, fn @event_id, nil -> {:error, :not_found} end)

  defp arrange(status) when status in [:took_place, :settling_up],
    do:
      stub(Bot.ServerMock, :get_event, fn @event_id, nil ->
        {:ok, event(%{status: Atom.to_string(status)})}
      end)

  defp arrange(:person_gone),
    do:
      stub(Bot.ServerMock, :get_person_discord_account_and_name, fn @person_id ->
        {:error, :not_found}
      end)

  defp arrange(:came_back),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:ok,
         %PersonalEventView{
           person_id: @person_id,
           event: event(%{}),
           participation_status: "interested",
           roster: []
         }}
      end)

  defp arrange(:view_not_found),
    do:
      stub(Bot.ServerMock, :get_personal_event_view, fn @event_id, @person_id ->
        {:error, :not_found}
      end)

  # The ports of a run: the mocks, a retry at once, an attempt given no
  # time, with a deadline a minute away, the stream's handler timeout, and `drawn` and `swept` that
  # drop what they get, with `changes`.
  defp ports(changes \\ %{}) do
    Map.merge(
      %{
        server: Bot.ServerMock,
        forums: Bot.ForumsMock,
        posts: Bot.ForumPostsMock,
        messages: Bot.PostMessagesMock,
        retry_delay: 0,
        deadline: System.monotonic_time(:millisecond) + 60_000,
        attempt_time: 0,
        handler_timeout: 15_000,
        drawn: fn _outcome -> :ok end,
        swept: fn _outcome -> :ok end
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
            person_id: @organizer_id,
            display_name: "Ada",
            discord_user_id: @organizer_discord_user_id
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
        }
      ],
      flags: 16
    }
  end
end
