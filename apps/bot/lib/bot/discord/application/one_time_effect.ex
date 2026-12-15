defmodule Bot.Discord.Application.OneTimeEffect do
  @moduledoc """
  Runs a one-time effect of the bot's consumer, so that no one gets it
  twice, whatever handles its domain event again: the confirm request
  (`Bot.Discord.Application.AskToConfirm`), the poll-closed notice
  (`Bot.Discord.Application.NotifyPollClosed`) and the bump of a date poll
  (`Bot.Discord.Application.BumpDatePoll`).

  The server records each effect of a domain event, named by its Event and
  Event version. A run claims the effect before it does any of it
  (`claimed/4`), and completes it once it did it whole (`completed/4`):

  - `:first`: no run claimed it, so none did any of it.
  - `{:resumed, first_claimed_at}`: a run claimed it and never completed it
    (killed at its timeout, its bot stopped, a failure), its lease over, or
    the run is this one trying once more: it may have done part of it since
    then, which the caller looks for
    (`Bot.Discord.Application.StoppedRunMessages`).
  - held: another run holds it, its lease not over, and may be doing it
    now. The run does nothing and fails with `:held`, which freezes the
    Event; the server's retry comes after the lease is over, and finds the
    effect completed or resumes it.
  - completed: a run did it whole. There is nothing left to do.
  """

  alias Bot.Discord.Application.Server

  @typedoc """
  An effect's kind: `name`, the one the server records it under; the steps
  a run's failure names when the server fails at claiming it
  (`claim_step`, with `:held` as the reason while another run holds it) or
  at completing it (`complete_step`); and `done_already`, the outcome of a
  run that finds it completed.
  """
  @type kind :: %{
          name: String.t(),
          claim_step: atom(),
          complete_step: atom(),
          done_already: atom()
        }

  @typedoc """
  What it needs of a run's ports: a server that claims and completes
  one-time effects, the name this run claims them under, its own, and how
  long a claim holds one, in milliseconds.
  """
  @type ports :: %{
          required(:server) => module(),
          required(:claimant) => String.t(),
          required(:claim_lease) => pos_integer(),
          optional(atom()) => term()
        }

  @typedoc "What it needs of the domain event the effect is for: its Event and Event version."
  @type request :: %{
          required(:event_id) => String.t(),
          required(:event_version) => pos_integer(),
          optional(atom()) => term()
        }

  @typedoc "How far an earlier run may have gone with an effect this run claimed."
  @type since :: :first | {:resumed, first_claimed_at :: DateTime.t()}

  @doc """
  Claims the effect `kind` of the domain event of `request` and does it
  with `do_effect`, given how far an earlier run may have gone. The caller
  completes it there, once it is done whole. Answers what `do_effect` does,
  the kind's `done_already` when a run completed it, or why it could not be
  claimed.
  """
  @spec claimed(ports(), kind(), request(), (since() -> result)) ::
          result | {:ok, atom()} | {:error, {atom(), reason :: term()}}
        when result: {:ok, term()} | {:error, term()}
  def claimed(ports, kind, request, do_effect) do
    case ports.server.claim_one_time_effect(
           effect(kind, request),
           ports.claimant,
           ports.claim_lease
         ) do
      {:ok, :first} -> do_effect.(:first)
      {:ok, {:resumed, _first_claimed_at} = resumed} -> do_effect.(resumed)
      {:ok, :held} -> {:error, {kind.claim_step, :held}}
      {:ok, :completed} -> {:ok, kind.done_already}
      {:error, reason} -> {:error, {kind.claim_step, reason}}
    end
  end

  @doc """
  Completes the effect `kind` of the domain event of `request`, done whole,
  so no later run does any of it: `outcome`, or the failure of the
  completion, which a retry completes, finding the effect done.
  """
  @spec completed(ports(), kind(), request(), outcome) ::
          {:ok, outcome} | {:error, {atom(), reason :: term()}}
        when outcome: term()
  def completed(ports, kind, request, outcome) do
    case ports.server.complete_one_time_effect(effect(kind, request)) do
      :ok -> {:ok, outcome}
      {:error, reason} -> {:error, {kind.complete_step, reason}}
    end
  end

  # The effect as the server records it.
  @spec effect(kind(), request()) :: Server.one_time_effect()
  defp effect(kind, request),
    do: %{effect: kind.name, event_id: request.event_id, event_version: request.event_version}
end
