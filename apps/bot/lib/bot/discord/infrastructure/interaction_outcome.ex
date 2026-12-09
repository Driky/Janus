defmodule Bot.Discord.Infrastructure.InteractionOutcome do
  @moduledoc """
  How an interaction the bot handles ended, which the consumer logs in one
  info line per interaction, so that a member's "nothing happened" can be
  traced.

  A handler's work gives one of:

    * `:done`: the member was answered with the work done;
    * `{:refused, reason}`: the member was answered that the work was not
      done, and the reason names why, such as `:start_passed`, a crash the
      handler caught and answered (`:crashed`) included;
    * `{:answer_failed, work}`: the work ended as `work` says (`:done` or a
      refusal), but Discord refused the answer, so the member may have
      seen nothing;
    * `{:answer_unknown, work}`: the work ended as `work` says, but the
      call that answers the member crashed, as one to Nostrum's rate
      limiter that times out exits, so whether Discord got the answer is
      not known: the bot stopped waiting, which is not Discord refusing.

  The interaction handling and the routing give the others:

    * `{:not_acknowledged, reason}`: the interaction was never acknowledged,
      so Discord showed the member that it failed: the call to acknowledge
      it failed (`:discord_call_failed`), or the bot has no handler for its
      command (`:no_handler`);
    * `{:crashed, step}`: the handler crashed in its acknowledgement or in
      its work, or the handling crashed outside the handler, in the
      routing or the runner (`:handling`), which is logged as an error
      apart.

  A reason is always an atom the bot chose, never a text from Discord or
  the member.
  """

  @typedoc "Why a handler's work answered that it was not done."
  @type reason :: atom()

  @typedoc "What a handler answered the member: the work done, or why not."
  @type answer :: :done | {:refused, reason()}

  @typedoc "How a handler's work ended, which it returns."
  @type work :: answer() | {:answer_failed, answer()} | {:answer_unknown, answer()}

  @typedoc "How an interaction ended."
  @type t ::
          work()
          | {:not_acknowledged, :discord_call_failed | :no_handler}
          | {:crashed, :acknowledgement | :work | :handling}
end
