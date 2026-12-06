defmodule Bot.Discord.Application.DraftEvent do
  @moduledoc """
  Drafts the event a member's submitted form asks for, for the Person
  acting, through the server.
  """

  alias Bot.Discord.Application.Server
  alias Bot.Discord.Domain.DiscordMember
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.DraftEventReply
  alias Bot.Discord.Domain.Event

  @typedoc """
  The member who submitted the form, their Person, the form's fields by
  their IDs as Discord hands them back, and the idempotency key of this
  submission.
  """
  @type input :: %{
          member: DiscordMember.t(),
          person: Server.resolved_person(),
          submitted: %{String.t() => String.t()},
          idempotency_key: String.t()
        }

  @doc """
  Runs the use case with `server`, an implementation of
  `Bot.Discord.Application.Server`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, DraftEventReply.failure()}
  def run(server, input) do
    with {:ok, draft} <- DraftEventForm.read(input.submitted) do
      server.draft_event(%{
        person_id: input.person.person_id,
        member: input.member,
        idempotency_key: input.idempotency_key,
        draft: draft
      })
    end
  end
end
