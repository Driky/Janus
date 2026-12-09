defmodule Bot.Discord.Infrastructure.DomainEventStreamSupervisor do
  @moduledoc """
  Supervises the reading of the server's domain events: first
  `Bot.Discord.Infrastructure.DomainEventHandlerSupervisor`, the task
  supervisor the handlers run under, then
  `Bot.Discord.Infrastructure.DomainEventStream`, which it hands as the
  stream's `:task_supervisor`. `rest_for_one`: the stream restarts with the
  handler supervisor it dispatches to, never the other way round.

  It keeps the stream's restarts out of `Bot.Supervisor`'s own count: a
  stream that keeps crashing is restarted here, with an explicit intensity
  of 3 restarts in 5 seconds, before this supervisor gives up and
  `Bot.Supervisor` restarts it, which counts as one restart there.

  A crash of the stream process on one stream message no longer stops the
  bot. Since the stream saves its checkpoint after every message, a
  restart meets that stream message again at once; so the stream reports
  the crash to the server, which parks the stream message at the third
  crash in a row there and saves the checkpoint at it, and the restart
  after that resumes past it. Three crashes per stream message, and
  possibly several bad stream messages in a row (a decode bug for one
  domain event type hits all of them), would exhaust the intensity, so
  the stream waits `:crash_restart_delay` after such a crash before it
  crashes: restarts at least `min_crash_restart_delay/0` apart never
  exceed it. The intensity and the delay are one invariant, which a test
  checks against `config/config.exs`.

  The stream gets an explicit shutdown time, derived from the configured
  values when this module is compiled: a crash report
  (`ServerClient.stream_call_timeout/0`), the crash restart delay and a
  checkpoint save (the same timeout), plus a second, 9 seconds with the
  configured values. That covers the stream's two waits that a stop can
  meet. On the crash path, a stop waits in the mailbox for the report and
  the delay, the stream then crashes, and its `terminate/2` saves nothing
  after a crash. On a graceful stop of a quiet stream, `terminate/2` makes
  one last save. It does not cover a stop that arrives while the stream
  handles a chunk: the stop waits for that chunk, each stream message of
  which may take up to the handler timeout and its own checkpoint save.
  Past the shutdown time the stream is killed and its last save is lost,
  which at-least-once covers, since every stream message before it saved
  its own position. The shutdown time stays below Docker's default stop
  grace period of 10 seconds, so Docker never kills the bot before this
  supervisor's own shutdown of the stream has run out; a test fails if the
  delay or the timeout is raised past it.

  The stream waits that delay only while the server counts the crashes,
  or may count the next one: after a crash it counted, and after a report
  that failed for a reason that may pass (the server unreachable, a
  timeout, a `5xx`, `408` or `429`, the split of
  `Bot.Discord.Infrastructure.StreamCheckpoints.refused?/1`). The coupling
  that remains is deliberate: a crash the stream cannot tie to a stream
  message (the parser, a timer), or one whose report the server refused
  for good (the `404` of a server older than the bot, a `422`, any other
  refused `4xx`) or that raised, which the server would never count and
  so never park, restarts the stream without that delay, and one that
  comes within moments of every start still exhausts `Bot.Supervisor`
  after four rounds and stops the bot, Discord connection included,
  rather than leave it up without the server's domain events. Each crash is
  logged. A handler that fails on a domain event (raises, throws, exits,
  returns an error or runs past its timeout) never crashes the stream:
  `Bot.Discord.Infrastructure.DomainEventDispatcher` catches and logs it,
  and the stream moves past the stream message.
  """

  use Supervisor

  # The restart intensity, set here rather than left to the defaults, since
  # the stream's :crash_restart_delay depends on it: see
  # min_crash_restart_delay/0.
  @max_restarts 3
  @max_seconds 5

  alias Bot.Discord.Infrastructure.DomainEventHandlerSupervisor
  alias Bot.Discord.Infrastructure.DomainEventStream
  alias Bot.Discord.Infrastructure.ServerClient

  # Covers the crash path (a crash report and the crash restart delay) and
  # the last save of a graceful stop, with a second to spare; not a stop
  # that waits for a chunk being handled (see the moduledoc).
  @crash_restart_delay Application.compile_env!(:bot, [
                         :domain_event_stream,
                         :crash_restart_delay
                       ])
  @shutdown_margin 1_000
  @stream_shutdown ServerClient.stream_call_timeout() + @crash_restart_delay +
                     ServerClient.stream_call_timeout() + @shutdown_margin

  @doc """
  Starts the handler supervisor and the stream, with `stream_options`, the
  `DomainEventStream` options but `:task_supervisor`, which it sets.
  """
  @spec start_link([DomainEventStream.option()]) :: Supervisor.on_start()
  def start_link(stream_options), do: Supervisor.start_link(__MODULE__, stream_options)

  @impl Supervisor
  def init(stream_options) do
    children = [
      DomainEventHandlerSupervisor,
      Supervisor.child_spec(
        {DomainEventStream,
         Keyword.put(stream_options, :task_supervisor, DomainEventHandlerSupervisor)},
        shutdown: @stream_shutdown
      )
    ]

    Supervisor.init(children,
      strategy: :rest_for_one,
      max_restarts: @max_restarts,
      max_seconds: @max_seconds
    )
  end

  @doc """
  The shortest `:crash_restart_delay` that keeps this supervisor from
  giving up while the stream crashes on stream messages, however many in a
  row, in ms: the fewest whole seconds that, times `max_restarts`, pass
  `max_seconds`. OTP stamps each restart in whole seconds and refuses one
  when `max_restarts` restarts are stamped at most `max_seconds` before it;
  restarts at least that many whole seconds apart never are.
  """
  # Its value follows from the two constants, which the spec does not pin.
  @dialyzer {:no_underspecs, min_crash_restart_delay: 0}
  @spec min_crash_restart_delay() :: pos_integer()
  def min_crash_restart_delay, do: (div(@max_seconds, @max_restarts) + 1) * 1_000
end
