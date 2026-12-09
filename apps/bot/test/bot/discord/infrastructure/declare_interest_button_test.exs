defmodule Bot.Discord.Infrastructure.DeclareInterestButtonTest do
  # Not async: capture_interaction_log/1 fails on any handler crash it
  # captures, and a log capture takes every process's lines.
  use ExUnit.Case, async: false

  import Bot.Test.Interactions
  import Mox

  alias Bot.Discord.Domain.InterestReply
  alias Bot.Discord.Infrastructure.ButtonRouter

  setup :set_mox_private
  setup :verify_on_exit!

  @person_id "01937f2c-6a1b-7c3d-8e4f-5a6b7c8d9e0f"
  @event_id "0193f1a2-7b3c-7def-8123-456789abcdef"
  @custom_id "declare_interest:#{@event_id}"

  setup do
    stub(Bot.ServerMock, :resolve_person, fn _member ->
      {:ok, %{person_id: @person_id, created?: false, roles: []}}
    end)

    stub(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, _response -> {:ok} end)

    stub_guild_without_admin_rights()
  end

  # The status card is public, so the click is answered privately: a
  # deferred private reply (type 5, flag 64), edited once the server has
  # recorded the interest. The card itself is redrawn from the domain
  # event, not by the click.
  test "declares interest for the Person who clicked, says privately they are on the roster and ends done" do
    interaction = button_interaction(@custom_id)
    expected_acknowledgement = %{type: 5, data: %{flags: 64}}
    expected_edit = %{content: InterestReply.interested()}
    test_pid = self()

    expect(Bot.DiscordApiMock, :create_interaction_response, fn _interaction, response ->
      send(test_pid, {:acknowledged, response})
      {:ok}
    end)

    expect(Bot.ServerMock, :declare_interest, fn @event_id, person_id ->
      send(test_pid, {:declared_for, person_id})
      :ok
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert ended == :done
    assert_received {:acknowledged, ^expected_acknowledgement}
    assert_received {:declared_for, @person_id}
    assert_received {:edited, ^expected_edit}
  end

  # The event was deleted, or the Person may not see it.
  test "says privately that the event is no longer available, and ends refused as not found" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: InterestReply.no_longer_available()}
    test_pid = self()

    stub(Bot.ServerMock, :declare_interest, fn @event_id, @person_id -> {:error, :not_found} end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_found}
  end

  # A draft is its organizers' alone and has never taken interest. A draft
  # has no post, so no click reaches here today; the server still answers
  # not_published for one, and the reply stays true should a draft's
  # button ever be shown.
  test "says privately that the event is not published yet, and ends refused as not published, for a draft" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: InterestReply.not_published()}
    test_pid = self()

    stub(Bot.ServerMock, :declare_interest, fn @event_id, @person_id ->
      {:error, :not_published}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :not_published}
  end

  # An event that took place, is settling up, done or cancelled takes no
  # more interest.
  test "says privately that the event no longer takes interest, and ends refused as no longer open, when it is past Scheduled" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: InterestReply.no_longer_takes_interest()}
    test_pid = self()

    stub(Bot.ServerMock, :declare_interest, fn @event_id, @person_id ->
      {:error, :no_longer_open}
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :no_longer_open}
  end

  # The interest may or may not have been recorded, and a repeat
  # declaration records nothing more: the member may click again.
  for {label, arrangement, reason} <- [
        {"the server is unavailable", :server_unavailable, :unavailable},
        {"the Person could not be resolved", :person_unresolved, :unavailable},
        {"resolving the Person crashed", :resolution_crashed, :crashed}
      ] do
    test "says privately that it could not confirm the interest, and ends refused, when #{label}" do
      interaction = button_interaction(@custom_id)
      expected_edit = %{content: InterestReply.not_confirmed()}
      test_pid = self()

      arrange(unquote(arrangement))

      expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
        send(test_pid, {:edited, edit})
        {:ok, %{}}
      end)

      {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

      assert_received {:edited, ^expected_edit}
      assert ended == {:refused, unquote(reason)}
    end
  end

  # A refusal does not pass with time, so the member is not told to click
  # again.
  test "says privately that it could not record the interest, and ends refused as rejected, when the server refuses" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: InterestReply.not_recorded()}
    test_pid = self()

    arrange(:server_rejects)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, _log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert ended == {:refused, :rejected}
  end

  # A bug in the bot is logged without the arguments its stack frames
  # carry, and the member still gets an answer.
  test "says privately that it could not confirm the interest, logs the crash and ends refused as crashed, when declaring crashes" do
    interaction = button_interaction(@custom_id)
    expected_edit = %{content: InterestReply.not_confirmed()}

    expected_line =
      "[error] Declaring interest from the button interaction 1300000000000000002 crashed: "

    test_pid = self()

    stub(Bot.ServerMock, :declare_interest, fn _event_id, _person_id ->
      raise ArgumentError, "bad port"
    end)

    expect(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, edit ->
      send(test_pid, {:edited, edit})
      {:ok, %{}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert_received {:edited, ^expected_edit}
    assert log =~ expected_line
    refute log =~ "bad port"
    assert ended == {:refused, :crashed}
  end

  # For example once the interaction's token has expired, 15 minutes after
  # the click: the interest is recorded, but the member is not told.
  test "logs a reply Discord refuses and ends done with its answer failed" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] Could not edit the private reply of the button interaction 1300000000000000002 " <>
        "after declaring interest: "

    stub(Bot.ServerMock, :declare_interest, fn @event_id, @person_id -> :ok end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      {:error, %Nostrum.Error.ApiError{status_code: 401, response: %{code: 50_027}}}
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    assert ended == {:answer_failed, :done}
  end

  # An exit is not Discord refusing: the member may have been told, and
  # the interest was recorded, which the line must not hide behind a crash.
  test "logs a reply whose call crashes and ends done, with whether its answer arrived unknown" do
    interaction = button_interaction(@custom_id)

    expected_line =
      "[error] The call to Discord that edits the private reply of the button interaction " <>
        "1300000000000000002 after declaring interest crashed, so whether Discord got it is " <>
        "unknown: ** (exit) time out"

    stub(Bot.ServerMock, :declare_interest, fn @event_id, @person_id -> :ok end)

    stub(Bot.DiscordApiMock, :edit_interaction_response, fn _interaction, _edit ->
      exit(:timeout)
    end)

    {ended, log} = with_interaction_log(fn -> ButtonRouter.route(interaction) end)

    assert log =~ expected_line
    refute log =~ "The handler of"
    assert ended == {:answer_unknown, :done}
  end

  defp arrange(:server_unavailable),
    do:
      stub(Bot.ServerMock, :declare_interest, fn _event_id, _person_id ->
        {:error, :unavailable}
      end)

  defp arrange(:server_rejects),
    do:
      stub(Bot.ServerMock, :declare_interest, fn _event_id, _person_id -> {:error, :rejected} end)

  defp arrange(:person_unresolved),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> {:error, :timeout} end)

  defp arrange(:resolution_crashed),
    do: stub(Bot.ServerMock, :resolve_person, fn _member -> raise ArgumentError, "bad port" end)
end
