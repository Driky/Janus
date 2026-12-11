defmodule Server.EventPlanning.Application do
  @moduledoc """
  The Event Planning context's application layer: its use cases. It may
  use the domain layer only; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :application,
    exports: [
      CancelEvent,
      ConfirmAttendance,
      CountParticipations,
      DeclareInterest,
      DeclineParticipation,
      DraftEvent,
      GetDraftToDraftAgain,
      GetEvent,
      GetPersonalEventView,
      LatestTimeZone,
      MarkEventsTookPlace,
      PublishEvent,
      RecordForumPost
    ]
end
