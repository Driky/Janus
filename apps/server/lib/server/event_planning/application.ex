defmodule Server.EventPlanning.Application do
  @moduledoc """
  The Event Planning context's application layer: its use cases. It may
  use the domain layer only; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :application,
    exports: [
      ArchiveDueEvents,
      BumpDatePolls,
      CancelEvent,
      CloseDatePoll,
      CloseDatePollsAtDeadline,
      ConfirmAttendance,
      CountParticipations,
      DatePollView,
      DeclareInterest,
      DeclineParticipation,
      DraftEvent,
      FindEventsByName,
      GetDatePoll,
      GetDraftToDraftAgain,
      GetEvent,
      GetPersonalEventView,
      GetRoster,
      LatestTimeZone,
      ListEvents,
      MarkEventsTookPlace,
      OpenDatePoll,
      PickDate,
      PublishEvent,
      RecordForumPost,
      RescheduleEvent,
      SetDate,
      SetPlace,
      VoteOnDatePoll,
      WithdrawParticipation
    ]
end
