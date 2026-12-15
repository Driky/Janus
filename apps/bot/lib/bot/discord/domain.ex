defmodule Bot.Discord.Domain do
  @moduledoc """
  The Discord context's domain layer: pure rules such as button IDs and
  status card contents. It uses nothing outside itself and Elixir's
  standard library; see `Bot.Discord`.
  """

  use Boundary,
    type: :strict,
    deps: [],
    exports: [
      AttendanceReply,
      ButtonId,
      ClosePollReply,
      ConfirmRequest,
      DateForm,
      DatesTab,
      DatePoll,
      DatePollForm,
      DeclineReply,
      DiscordMember,
      DraftEventForm,
      DraftEventReply,
      Event,
      EventChoice,
      EventForumPost,
      EventId,
      EventList,
      EventListEntry,
      EventListPage,
      EventOrganizer,
      EventSchedule,
      EventTime,
      Following,
      Forum,
      ForumLock,
      ForumPost,
      ForumSetup,
      ForumTag,
      InterestReply,
      ModeChoice,
      OverviewTab,
      PermissionOverwrite,
      PersonalEventView,
      PickDateChoice,
      PickDateReply,
      PlaceForm,
      PollClosedNotice,
      PostMessage,
      RosterParticipant,
      ServerPing,
      SetupCard,
      StartHere,
      StatusCard,
      VoteReply,
      WithdrawalNotice,
      WithdrawReply
    ]
end
