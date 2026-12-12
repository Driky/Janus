defmodule Server.EventPlanning.Domain do
  @moduledoc """
  The Event Planning context's domain layer: the Event aggregate and its
  value objects. It uses nothing outside itself; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :domain,
    exports: [
      AttendanceConfirmed,
      ChannelId,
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
