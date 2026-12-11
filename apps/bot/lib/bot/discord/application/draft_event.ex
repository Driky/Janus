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
  The member who submitted the form, their Person (nil when the server
  could not resolve it), the mode of the form, its fields by their IDs as
  Discord hands them back, the idempotency key of this submission, and
  the draft a Draft again form drafts again from, by its event ID, nil for
  a new event's form.
  """
  @type input :: %{
          member: DiscordMember.t(),
          person: Server.resolved_person() | nil,
          mode: DraftEventForm.mode(),
          submitted: %{String.t() => String.t()},
          idempotency_key: String.t(),
          drafted_again_from: String.t() | nil
        }

  @doc """
  Runs the use case with `server`, an implementation of
  `Bot.Discord.Application.Server`.
  """
  @spec run(module(), input()) :: {:ok, Event.t()} | {:error, DraftEventReply.failure()}
  def run(server, input) do
    with {:ok, draft} <- DraftEventForm.read(input.mode, input.submitted),
         {:ok, person} <- person(input.person) do
      server.draft_event(%{
        person_id: person.person_id,
        member: input.member,
        idempotency_key: input.idempotency_key,
        draft: draft,
        drafted_again_from: input.drafted_again_from
      })
    end
  end

  # The form is read first, so a mistake in it is pointed out either way.
  defp person(nil), do: {:error, :person_unresolved}
  defp person(person), do: {:ok, person}
end
