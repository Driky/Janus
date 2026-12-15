defmodule Server.EventPlanning.Domain do
  @moduledoc """
  The Event Planning context's domain layer: the Event, Participation and
  DatePoll aggregates and their value objects. It uses nothing outside itself; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :domain,
    exports: [
      AttendanceConfirmed,
      AvailabilityChanged,
      AvailabilitySubmitted,
      Ballot,
      ChannelId,
      DateChosen,
      DateOption,
      DateOptionId,
      DatePoll,
      DatePollClosed,
      DatePollId,
      DatePollOpened,
      DatePollRepository,
      Description,
      DraftRequest,
      DiscordServerId,
      DomainError,
      Event,
      EventArchived,
      EventDrafted,
      EventDuration,
      EventPublished,
      EventRescheduled,
      EventId,
      EventRepository,
      EventStatus,
      EventTookPlace,
      ForumChannels,
      ForumPostReference,
      IdempotencyKey,
      InterestDeclared,
      ParticipantWithdrew,
      Participation,
      ParticipationDeclined,
      ParticipationRepository,
      PersonId,
      Place,
      RosterChanged,
      Schedule,
      TimeZone,
      Title
    ]
end
