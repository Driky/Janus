defmodule Bot.Discord.Infrastructure.DraftEventSubmissionTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Infrastructure.DraftEventSubmission
  alias Bot.Discord.Infrastructure.ModalRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  # The draft a Draft again form is prefilled from, whose start has passed.
  @draft_id "0193f1a2-0000-7def-8123-456789abcdef"

  @submitted %{
    "title" => "Picnic by the lake",
    "description" => "Bring something to share.",
    "start" => "2099-12-12 19:00",
    "duration" => "3h",
    "time_zone" => "Europe/Paris"
  }

  # The forms whose submission is drafted: the New event form, which
  # drafts a fixed date, the Call for interest form, and each opened by
  # Draft again, tied to the draft it is prefilled from, whose Try again
  # is the Draft again button of that draft, whatever its mode.
  # Each row: the form, its custom ID, the custom ID of the Try again on a
  # reply for an event it did not draft, which opens it again, and the
  # failure of a duration typed with no start, which a fixed date cannot
  # read and a call for interest's tentative date misses.
  @forms [
    {"New event", "draft_event", "draft_event", :invalid_start},
    {"Call for interest", "draft_call_for_interest", "draft_call_for_interest", :missing_start},
    {"Draft again", "draft_again:#{@draft_id}", "draft_again:#{@draft_id}", :invalid_start},
    {"Call for interest Draft again", "draft_again_call_for_interest:#{@draft_id}",
     "draft_again:#{@draft_id}", :missing_start}
  ]

  # Each way a submission drafts no event: how it comes about, the failure
  # the member is told, and the reason the submission ends refused with,
  # which never carries the server's own words.
  @failures [
    {"the Person could not be resolved", :person_unresolved, :person_unresolved,
     :person_unresolved},
    {"resolving the Person crashed", :resolution_crashed, :crashed, :crashed},
    {"the start cannot be read", :unreadable_start, :invalid_start, :invalid_start},
    {"the duration cannot be read", :unreadable_duration, :invalid_duration, :invalid_duration},
    {"a start comes with no duration", :no_duration, :missing_duration, :missing_duration},
    {"a start comes with no time zone", :no_time_zone, :missing_time_zone, :missing_time_zone},
    {"a start comes with neither a duration nor a time zone", :no_duration_nor_time_zone,
     :missing_duration_and_time_zone, :missing_duration_and_time_zone},
    {"the server is unavailable", :server_unavailable, :unavailable, :unavailable},
    {"the Discord server has no forum channel", :no_forum_channel, :no_forum_channel,
     :no_forum_channel},
    {"the server refuses the title", :blank_title, :blank_title, :blank_title},
    {"the server refuses the zone", :unknown_time_zone, :unknown_time_zone, :unknown_time_zone},
    {"the server refuses the start", :past_start, {:refused_start, "the start is in the past"},
     :refused_start},
    {"the server refuses otherwise", :rejected, :rejected, :rejected}
  ]

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # Drafting asks the server, which may take its timeout and a retry, so
  # the submission is acknowledged with a reply only the member sees, the
  # bot thinking (type 5, flag 64), then edited.
  test "acknowledges the submission with a private deferred reply" do
    interaction = modal_submit_interaction("draft_event", @submitted)
    expected_response = %{type: 5, data: %{flags: 64}}
    test_pid = self()

    stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, drafted_event()} end)
    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    capture_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:acknowledged, ^expected_response}
  end

  # The submission's interaction ID is the key: a retry of the same
  # submission drafts once, and another submission is another draft. A
  # Draft again form is the form of its draft's mode under another custom
  # ID: its submission drafts a new event, under its own key, as that
  # form's submission does.
  for {form, custom_id, _try_again_id, _no_start} <- @forms do
    test "drafts the event of a #{form} submission for the acting Person, under the submission's key, edits the reply into its setup card and ends done" do
      interaction = modal_submit_interaction(unquote(custom_id), @submitted)
      expected_key = "discord-interaction:#{interaction.id}"
      expected_card = drafted_card_edit()
      test_pid = self()

      expect(Bot.ServerMock, :draft_event, fn request ->
        send(test_pid, {:drafted, request.person_id, request.idempotency_key})
        {:ok, drafted_event()}
      end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:drafted, @person_id, ^expected_key}
      assert_received {:edited, ^expected_card}
      assert ended == :done
    end
  end

  # A form opened by Draft again names the draft it is prefilled from, so
  # the server gives the new draft that draft's place, which the form
  # cannot carry; a new event's form names none.
  for {form, custom_id, expected_source} <- [
        {"New event", "draft_event", nil},
        {"Call for interest", "draft_call_for_interest", nil},
        {"Draft again", "draft_again:#{@draft_id}", @draft_id},
        {"Call for interest Draft again", "draft_again_call_for_interest:#{@draft_id}", @draft_id}
      ] do
    test "drafts the event of a #{form} submission naming the draft it drafts again from, if any" do
      interaction = modal_submit_interaction(unquote(custom_id), @submitted)
      expected_source = unquote(expected_source)
      test_pid = self()

      expect(Bot.ServerMock, :draft_event, fn request ->
        send(test_pid, {:drafted_again_from, request.drafted_again_from})
        {:ok, drafted_event()}
      end)

      stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
        {:ok, %{}}
      end)

      {_ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

      assert_received {:drafted_again_from, ^expected_source}
    end
  end

  # The Call for interest form drafts a call for interest, with no date
  # when its start and duration are left empty, the prefilled zone left
  # aside.
  test "drafts a call for interest with no date from a Call for interest submission with no start and no duration" do
    submitted = %{@submitted | "start" => "", "duration" => ""}
    interaction = modal_submit_interaction("draft_call_for_interest", submitted)
    test_pid = self()

    expected_draft = %{
      title: "Picnic by the lake",
      description: "Bring something to share.",
      mode: :call_for_interest,
      schedule: nil
    }

    expect(Bot.ServerMock, :draft_event, fn request ->
      send(test_pid, {:drafted, request.draft})
      {:ok, drafted_event()}
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:drafted, ^expected_draft}
    assert ended == :done
  end

  # A call for interest may carry a tentative date, which the server
  # takes as a fixed date's schedule, the event staying a call for
  # interest.
  test "drafts a call for interest with its tentative date from a Call for interest submission with a start" do
    interaction = modal_submit_interaction("draft_call_for_interest", @submitted)
    test_pid = self()

    expected_draft = %{
      title: "Picnic by the lake",
      description: "Bring something to share.",
      mode: :call_for_interest,
      schedule: %{
        starts_at_local: "2099-12-12T19:00",
        duration_minutes: 180,
        time_zone: "Europe/Paris"
      }
    }

    expect(Bot.ServerMock, :draft_event, fn request ->
      send(test_pid, {:drafted, request.draft})
      {:ok, drafted_event()}
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:drafted, ^expected_draft}
    assert ended == :done
  end

  # Drafting again from a call for interest drafts a call for interest.
  test "drafts a call for interest from a Call for interest Draft again submission" do
    submitted = %{@submitted | "start" => "", "duration" => ""}

    interaction =
      modal_submit_interaction("draft_again_call_for_interest:#{@draft_id}", submitted)

    test_pid = self()

    expect(Bot.ServerMock, :draft_event, fn request ->
      send(test_pid, {:drafted, request.draft.mode, request.draft.schedule})
      {:ok, drafted_event()}
    end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit -> {:ok, %{}} end)

    {ended, _log} = with_interaction_log(fn -> ModalRouter.route(interaction) end)

    assert_received {:drafted, :call_for_interest, nil}
    assert ended == :done
  end

  # Each failure edits the reply into what happened and what to do, with a
  # Try again button that opens the form submitted again: Discord cannot
  # open a form in answer to a form. A Draft again form's is the Draft
  # again button of its draft, which opens the form prefilled from it
  # again, not the New event form with only a zone. What was typed is lost
  # either way: a custom ID cannot carry it.
  for {form, custom_id, try_again_id, no_start} <- @forms,
      {label, arrangement, expected_failure, reason} <-
        [{"a duration comes with no start", :no_start, no_start, no_start} | @failures] do
    test "edits the reply to a #{form} submission into what happened and a Try again button that opens it again, and ends refused, when #{label}" do
      expected_edit = %{
        content: DraftEventReply.failure(unquote(Macro.escape(expected_failure))),
        embeds: [],
        components: [
          %{
            type: 1,
            components: [
              %{type: 2, style: 2, label: "Try again", custom_id: unquote(try_again_id)}
            ]
          }
        ]
      }

      test_pid = self()
      submitted = arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} =
        with_interaction_log(fn ->
          ModalRouter.route(modal_submit_interaction(unquote(custom_id), submitted))
        end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # Discord shows the bot thinking until the reply is edited, so a bug in
  # the bot still ends in a reply, with the Try again of the form
  # submitted, and the crash is logged without the arguments its stack
  # frames carry.
  for {form, custom_id, try_again_id, _no_start} <- @forms do
    test "edits the reply to a #{form} submission into the crash reply and a Try again button that opens it again, logs the crash and ends refused as crashed, when drafting crashes" do
      expected_edit = %{
        content: DraftEventReply.failure(:crashed),
        embeds: [],
        components: [
          %{
            type: 1,
            components: [
              %{type: 2, style: 2, label: "Try again", custom_id: unquote(try_again_id)}
            ]
          }
        ]
      }

      expected_line =
        "[error] Drafting the event of the form submission 1300000000000000006 crashed: "

      test_pid = self()

      stub(Bot.ServerMock, :draft_event, fn _request -> raise ArgumentError, "bad port" end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, log} =
        with_interaction_log(fn ->
          ModalRouter.route(modal_submit_interaction(unquote(custom_id), @submitted))
        end)

      assert_received {:edited, ^expected_edit}
      assert log =~ expected_line
      assert ended == {:refused, :crashed}
    end
  end

  # Drawing the card is guarded apart from the drafting: the event exists
  # by then, so the reply says so and offers no Try again, which would
  # draft a second event under a new key, whichever form was submitted. A
  # server that breaks the contract, answering a duration of 0 minutes,
  # which the generated client does not check, makes the card refuse the
  # event.
  for {form, custom_id, _try_again_id, _no_start} <- @forms do
    test "edits the reply to a #{form} submission into saying the event was drafted, with no Try again, logs the crash and ends done, when drawing the card crashes" do
      unwritable = %{
        drafted_event()
        | schedule: %{drafted_event().schedule | duration_minutes: 0}
      }

      expected_edit = %{content: DraftEventReply.card_not_shown(), embeds: [], components: []}

      expected_line =
        "[error] Drawing the setup card of event #{@event_id}, drafted from the form submission " <>
          "1300000000000000006, crashed: "

      test_pid = self()

      stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, unwritable} end)

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, log} =
        with_interaction_log(fn ->
          ModalRouter.route(modal_submit_interaction(unquote(custom_id), @submitted))
        end)

      assert_received {:edited, ^expected_edit}
      assert log =~ expected_line
      assert ended == :done
    end
  end

  # The Try again of a failure reply is chosen by the submitted form's
  # custom ID, and there is none for a form it was not written for: a form
  # routed here later without its Try again would leave the member's reply
  # thinking until Discord gives up. Every form the router hands to drafting
  # has one, under a custom ID tied as its route says.
  for {action, {DraftEventSubmission, event_tie}} <- ModalRouter.routes() do
    custom_id = if event_tie == :event, do: "#{action}:#{@draft_id}", else: action

    test "has a Try again for a failure of the #{action} form, which the router hands to drafting" do
      {:ok, form_id} = ButtonId.decode(unquote(custom_id))

      assert [%{label: "Try again"}] = DraftEventReply.controls(form_id)
    end
  end

  # Nothing can answer once the edit itself fails: the member sees the bot
  # thinking until Discord gives up on the interaction.
  test "logs an edit of the reply that Discord refuses and ends done with its answer failed" do
    expected_line =
      "[error] Could not edit the reply to the form submission 1300000000000000006: "

    stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, drafted_event()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 404, response: %{code: 10_015}}}
    end)

    {ended, log} =
      with_interaction_log(fn ->
        ModalRouter.route(modal_submit_interaction("draft_event", @submitted))
      end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the edit may have reached it, and the
  # event was drafted.
  test "logs an edit of the reply that crashes and ends done, with whether its answer arrived unknown" do
    expected_line =
      "[error] The call to Discord that edits the reply to the form submission " <>
        "1300000000000000006 crashed, so whether Discord got it is unknown: ** (exit) time out"

    stub(Bot.ServerMock, :draft_event, fn _request -> {:ok, drafted_event()} end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} =
      with_interaction_log(fn ->
        ModalRouter.route(modal_submit_interaction("draft_event", @submitted))
      end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  # How each failure comes about; returns what the member typed.
  defp arrange(:person_unresolved) do
    stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)
    @submitted
  end

  defp arrange(:resolution_crashed) do
    stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)
    @submitted
  end

  defp arrange(:no_start), do: %{@submitted | "start" => ""}
  defp arrange(:unreadable_start), do: %{@submitted | "start" => "12/12/2026 19:00"}
  defp arrange(:unreadable_duration), do: %{@submitted | "duration" => "three hours"}
  defp arrange(:no_duration), do: %{@submitted | "duration" => ""}
  defp arrange(:no_time_zone), do: %{@submitted | "time_zone" => ""}

  defp arrange(:no_duration_nor_time_zone),
    do: %{@submitted | "duration" => "", "time_zone" => ""}

  defp arrange(server_failure) do
    reason =
      %{
        server_unavailable: :unavailable,
        no_forum_channel: :no_forum_channel,
        blank_title: :blank_title,
        unknown_time_zone: :unknown_time_zone,
        past_start: {:refused_start, "the start is in the past"},
        rejected: :rejected
      }
      |> Map.fetch!(server_failure)

    stub(Bot.ServerMock, :draft_event, fn _request -> {:error, reason} end)
    @submitted
  end

  # The reply edited into the setup card of drafted_event/0.
  defp drafted_card_edit do
    %{
      content: "",
      embeds: [
        %{
          title: "Picnic by the lake",
          description: "Bring something to share.",
          fields: [
            %{
              name: "When",
              value:
                "Sat 12 Dec 2099, 19:00 to 22:00, Europe/Paris\n" <>
                  "In your time zone: <t:4100781600:F> (<t:4100781600:R>)"
            },
            %{name: "Duration", value: "3 hours"},
            %{name: "Where", value: "No place set yet."}
          ],
          footer: %{text: "Draft: only its organizers see it until it is published."}
        }
      ],
      components: [
        %{
          type: 1,
          components: [
            %{type: 2, style: 2, label: "Publish", custom_id: "publish_event:#{@event_id}"},
            %{type: 2, style: 2, label: "Refresh", custom_id: "refresh_setup_card:#{@event_id}"},
            %{type: 2, style: 2, label: "Set place", custom_id: "set_place:#{@event_id}"},
            %{type: 2, style: 4, label: "Cancel event", custom_id: "cancel_event:#{@event_id}"}
          ]
        }
      ]
    }
  end

  defp drafted_event do
    %Event{
      event_id: @event_id,
      title: "Picnic by the lake",
      description: "Bring something to share.",
      status: "draft",
      mode: :fixed_date,
      schedule: %EventSchedule{
        starts_at: ~U[2099-12-12 18:00:00Z],
        ends_at: ~U[2099-12-12 21:00:00Z],
        time_zone: "Europe/Paris",
        duration_minutes: 180
      }
    }
  end
end
