# Elixir DDD Patterns

Functional core: entities and aggregates are plain structs, and every
"mutation" is a function that returns a new struct with the same identity.
Commands return `{:ok, struct}` or `{:error, reason}`; `!` variants raise
`DomainError` and are meant for trusted input (seeds, tests, values already
validated upstream). Domain modules use only the standard library and OTP (plus,
optionally, `Ecto.Schema` / `Ecto.Changeset`; see
[Ecto in the domain](#ecto-in-the-domain)).

The examples target **Elixir 1.20 on OTP 28**: the built-in `JSON` module,
`Enum.sum_by/2`, and the gradual type checker, which infers types from patterns
and guards. Struct patterns in function heads (`%BookingId{}`) give the checker
and the reader the most to work with; `@spec` stays as documentation and for
Dialyzer. See [Fallbacks](#fallbacks) for older versions.

## Contents

- [Project layout](#project-layout)
- [Domain errors](#domain-errors)
- [Value Object](#value-object)
- [Entity](#entity)
- [Aggregate](#aggregate)
- [Domain Service](#domain-service)
- [Repository](#repository)
- [Domain Events](#domain-events)
- [Event Bus](#event-bus)
- [Application Service](#application-service)
- [Notification Events](#notification-events)
- [Outbox and integration events](#outbox-and-integration-events)
- [Ecto in the domain](#ecto-in-the-domain)
- [Fallbacks](#fallbacks)

## Project layout

```
lib/my_app/
├── booking/        # MyApp.Booking.*: value objects, entities, aggregates, events, behaviours
├── use_cases/      # MyApp.UseCases.*: application services, EventBus, UnitOfWork behaviour
├── infra/          # MyApp.Infra.*: Ecto schemas, repositories, outbox relay, gateways, handlers
├── workers/        # MyApp.Workers.*: interface layer for jobs (Oban workers call a use case)
├── wiring.ex       # composition root: picks implementations, registers event handlers
└── application.ex  # OTP application callback: supervision tree
lib/my_app_web/     # MyAppWeb.*: interface layer (JSON controllers, channels, LiveViews: whichever exist)
```

`MyAppWeb` holds whatever this backend exposes: a LiveView UI, a JSON API with
`*JSON` view modules, Phoenix channels for a websocket client, or several of
these. When the UI is a separate project (Svelte, React, Tauri), `MyAppWeb` is
only controllers, JSON views and channels; map domain structs to response maps
there rather than deriving `JSON.Encoder` on domain structs, because the
response shape is now a contract with another codebase.

Dependencies point inward: interface modules (`MyAppWeb`, `MyApp.Workers`)
call `MyApp.UseCases` and may use domain structs, `MyApp.Infra` uses the use
cases and the domain, `MyApp.UseCases` uses only the domain, and `MyApp.Booking`
uses nothing but the standard library (plus `Ecto.Schema` / `Ecto.Changeset`
if you take the pragmatic option). Only `MyApp.Wiring` and `MyApp.Application`
reference everything.

The application layer is called `MyApp.UseCases` because `mix new --sup` and
Phoenix already use `MyApp.Application` for the OTP application module.
Enforce the direction of every edge with the ratchet test in
[testing.md](testing.md#ratchet-test).

Phoenix contexts (`MyApp.Bookings`) are application services in practice. Keep
them thin: load, call domain functions, own the transaction, dispatch events.
A context that checks `booking.status` itself has pulled a domain rule out of
the domain.

## Domain errors

Business failures are reason terms in `{:error, reason}` tuples, always
`{tag, message}` so callers can match on the tag and log the message. One
exception type carries the same reason for the bang variants, so a rejected
rule is never confused with a bug (`FunctionClauseError`, `MatchError`).

```elixir
defmodule MyApp.Booking.DomainError do
  defexception [:reason, :message]

  @type reason ::
          {:invalid, String.t()}
          | {:invariant_violation, String.t()}
          | {:not_found, String.t()}

  @impl true
  def exception({_tag, message} = reason), do: %__MODULE__{reason: reason, message: message}

  @spec unwrap!({:ok, value} | {:error, reason()}) :: value when value: term()
  def unwrap!({:ok, value}), do: value
  def unwrap!({:error, reason}), do: raise(__MODULE__, reason)
end
```

## Value Object

Immutable by nature, and struct equality is structural: `==` compares every
field. That is why a value object needs a **canonical representation**: the
constructor normalizes (`"eur"` becomes `"EUR"`) so equal values are always
`==`. Money is stored in integer minor units: floats lose cents.

```elixir
defmodule MyApp.Booking.Money do
  alias MyApp.Booking.DomainError

  @derive {JSON.Encoder, only: [:amount_minor, :currency]}
  @enforce_keys [:amount_minor, :currency]
  defstruct [:amount_minor, :currency]

  @type t :: %__MODULE__{amount_minor: non_neg_integer(), currency: String.t()}

  @spec new(term(), term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(amount_minor, currency)
      when is_integer(amount_minor) and amount_minor >= 0 and is_binary(currency) do
    normalized = String.upcase(currency, :ascii)

    if currency_code?(normalized) do
      {:ok, %__MODULE__{amount_minor: amount_minor, currency: normalized}}
    else
      {:error, {:invalid, "invalid currency: #{inspect(currency)}"}}
    end
  end

  def new(amount_minor, _currency) when is_integer(amount_minor),
    do: {:error, {:invalid, "amount cannot be negative"}}

  def new(_amount_minor, _currency),
    do: {:error, {:invalid, "amount must be an integer number of minor units"}}

  @spec new!(integer(), String.t()) :: t()
  def new!(amount_minor, currency), do: amount_minor |> new(currency) |> DomainError.unwrap!()

  @spec zero(String.t()) :: {:ok, t()} | {:error, DomainError.reason()}
  def zero(currency), do: new(0, currency)

  @spec add(t(), t()) :: {:ok, t()} | {:error, DomainError.reason()}
  def add(%__MODULE__{currency: currency} = a, %__MODULE__{currency: currency} = b),
    do: new(a.amount_minor + b.amount_minor, currency)

  def add(%__MODULE__{}, %__MODULE__{}), do: {:error, {:invalid, "currency mismatch"}}

  # Cannot fail for a non-negative factor, so it returns the value directly.
  @spec multiply(t(), number()) :: t()
  def multiply(%__MODULE__{} = money, factor) when is_number(factor) and factor >= 0,
    do: %{money | amount_minor: round(money.amount_minor * factor)}

  @spec from_json(map()) :: {:ok, t()} | {:error, DomainError.reason()}
  def from_json(%{"amount_minor" => amount_minor, "currency" => currency}),
    do: new(amount_minor, currency)

  defp currency_code?(<<a, b, c>>) when a in ?A..?Z and b in ?A..?Z and c in ?A..?Z, do: true
  defp currency_code?(_), do: false
end
```

Identifiers are value objects too. Elixir has no branded types, so wrap each ID
in its own one-field struct: a function head that matches `%BookingId{}` rejects
a `TripId`, and the type checker can flag the mix-up at compile time.

```elixir
defmodule MyApp.Booking.BookingId do
  alias MyApp.Booking.DomainError

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: String.t()}

  @spec new(term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(value) when is_binary(value) and value != "", do: {:ok, %__MODULE__{value: value}}
  def new(_value), do: {:error, {:invalid, "BookingId cannot be empty"}}

  @spec new!(String.t()) :: t()
  def new!(value), do: value |> new() |> DomainError.unwrap!()
end

# MyApp.Booking.TripId is identical, with its own module name.
```

## Entity

Has identity, state that changes over its life. A change returns a new struct
with the same `id`. Behaviour lives in the entity's module, not in a service
that rewrites fields. Struct fields are always readable and writable from
outside; treat the struct as opaque and change it only through its module.

```elixir
defmodule MyApp.Booking.Booking do
  alias MyApp.Booking.{BookingConfirmed, BookingId, DomainError, DomainEvent, TripId}

  @type status :: :draft | :confirmed | :cancelled

  @enforce_keys [:id, :trip_id, :traveler_email]
  defstruct [:id, :trip_id, :traveler_email, status: :draft, traveler_count: 0, events: []]

  @type t :: %__MODULE__{
          id: BookingId.t(),
          trip_id: TripId.t(),
          traveler_email: String.t(),
          status: status(),
          traveler_count: non_neg_integer(),
          events: [DomainEvent.t()]
        }

  @spec new(BookingId.t(), TripId.t(), String.t()) :: t()
  def new(%BookingId{} = id, %TripId{} = trip_id, traveler_email)
      when is_binary(traveler_email),
      do: %__MODULE__{id: id, trip_id: trip_id, traveler_email: traveler_email}

  @spec add_traveler(t()) :: {:ok, t()} | {:error, DomainError.reason()}
  def add_traveler(%__MODULE__{status: :draft} = booking),
    do: {:ok, %{booking | traveler_count: booking.traveler_count + 1}}

  def add_traveler(%__MODULE__{}),
    do: {:error, {:invariant_violation, "cannot modify a non-draft booking"}}

  @spec confirm(t()) :: {:ok, t()} | {:error, DomainError.reason()}
  def confirm(%__MODULE__{status: :draft, traveler_count: 0}),
    do: {:error, {:invariant_violation, "cannot confirm a booking without travelers"}}

  def confirm(%__MODULE__{status: :draft} = booking) do
    confirmed = %{booking | status: :confirmed}
    {:ok, record(confirmed, BookingConfirmed.new(confirmed))}
  end

  def confirm(%__MODULE__{}),
    do: {:error, {:invariant_violation, "only draft bookings can be confirmed"}}

  @doc "Returns the recorded events, oldest first, and the booking without them."
  @spec pull_events(t()) :: {[DomainEvent.t()], t()}
  def pull_events(%__MODULE__{events: events} = booking),
    do: {Enum.reverse(events), %{booking | events: []}}

  defp record(booking, event), do: %{booking | events: [event | booking.events]}
end
```

## Aggregate

Root entity controls all mutations. Children are reached only through the root
module, and the root enforces the invariant across them: a trip never has more
reserved seats than its capacity.

```elixir
defmodule MyApp.Booking.Trip do
  alias MyApp.Booking.{BookingId, DomainError, Money, TripId}
  alias MyApp.Booking.Trip.SeatReservation

  @enforce_keys [:id, :capacity, :price_per_seat]
  defstruct [:id, :capacity, :price_per_seat, reservations: %{}]

  @type t :: %__MODULE__{
          id: TripId.t(),
          capacity: pos_integer(),
          price_per_seat: Money.t(),
          reservations: %{BookingId.t() => SeatReservation.t()}
        }

  @spec new(TripId.t(), term(), Money.t()) :: {:ok, t()} | {:error, DomainError.reason()}
  def new(%TripId{} = id, capacity, %Money{} = price_per_seat)
      when is_integer(capacity) and capacity > 0,
      do: {:ok, %__MODULE__{id: id, capacity: capacity, price_per_seat: price_per_seat}}

  def new(%TripId{}, _capacity, %Money{}),
    do: {:error, {:invalid, "capacity must be a positive integer"}}

  @spec reserved_seats(t()) :: non_neg_integer()
  def reserved_seats(%__MODULE__{reservations: reservations}),
    do: reservations |> Map.values() |> Enum.sum_by(& &1.seats)

  @spec available_seats(t()) :: integer()
  def available_seats(%__MODULE__{} = trip), do: trip.capacity - reserved_seats(trip)

  @spec reserve_seats(t(), BookingId.t(), term()) :: {:ok, t()} | {:error, DomainError.reason()}
  def reserve_seats(%__MODULE__{} = trip, %BookingId{} = booking_id, seats) do
    with {:ok, reservation} <- SeatReservation.new(booking_id, seats),
         :ok <- ensure_available(trip, seats - held_by(trip, booking_id)) do
      {:ok, put_in(trip.reservations[booking_id], reservation)}
    end
  end

  @spec release_seats(t(), BookingId.t()) :: t()
  def release_seats(%__MODULE__{} = trip, %BookingId{} = booking_id),
    do: %{trip | reservations: Map.delete(trip.reservations, booking_id)}

  defp held_by(trip, booking_id) do
    case Map.fetch(trip.reservations, booking_id) do
      {:ok, reservation} -> reservation.seats
      :error -> 0
    end
  end

  defp ensure_available(trip, requested) do
    available = available_seats(trip)

    if requested <= available do
      :ok
    else
      message = "trip #{trip.id.value} has #{available} seats left, #{requested} requested"
      {:error, {:invariant_violation, message}}
    end
  end
end

defmodule MyApp.Booking.Trip.SeatReservation do
  # An entity inside the Trip aggregate. Nested under Trip and hidden from the
  # docs; only Trip builds or changes it.
  @moduledoc false
  alias MyApp.Booking.BookingId

  @enforce_keys [:booking_id, :seats]
  defstruct [:booking_id, :seats]

  @type t :: %__MODULE__{booking_id: BookingId.t(), seats: pos_integer()}

  def new(%BookingId{} = booking_id, seats) when is_integer(seats) and seats > 0,
    do: {:ok, %__MODULE__{booking_id: booking_id, seats: seats}}

  def new(%BookingId{}, _seats), do: {:error, {:invalid, "seats must be a positive integer"}}
end
```

**A process is not the aggregate.** A GenServer per trip looks like a natural
way to serialize reservations, but the aggregate is the struct and its pure
functions. A process is a runtime choice: its state dies with it unless
persisted, it becomes a bottleneck and a single point of failure, and it cannot
join the database transaction that saves the booking. Lock the row instead (see
[Repository](#repository)). If you do need a process (a cache, a relay), it
belongs in the application or infrastructure layer and calls the pure
functions.

## Domain Service

Stateless operations that don't belong to a single entity. A behaviour is worth
it only when implementations are swapped (per tenant, per test); otherwise a
plain module of functions is enough.

```elixir
defmodule MyApp.Booking.PricingService do
  alias MyApp.Booking.{Booking, Money, Trip}

  @type tier :: :standard | :premium

  @callback price_for(Booking.t(), Trip.t(), tier()) :: Money.t()
end

defmodule MyApp.Booking.StandardPricing do
  @behaviour MyApp.Booking.PricingService
  alias MyApp.Booking.{Booking, Money, Trip}

  @impl true
  def price_for(%Booking{} = booking, %Trip{} = trip, tier) do
    gross = Money.multiply(trip.price_per_seat, booking.traveler_count)

    case tier do
      :premium -> Money.multiply(gross, 0.9)
      :standard -> gross
    end
  end
end
```

## Repository

Persistence abstraction for aggregate roots only (`Booking` and `Trip`, never
`SeatReservation`). The behaviour lives in the domain; implementations live in
infrastructure and map between domain structs and Ecto schemas. With Ecto the
transaction belongs to the calling process, so the callbacks take no
transaction argument: any call made inside `UnitOfWork.run/1` joins it.

```elixir
defmodule MyApp.Booking.BookingRepository do
  alias MyApp.Booking.{Booking, BookingId, DomainError}

  @callback find_by_id(BookingId.t()) :: {:ok, Booking.t()} | {:error, DomainError.reason()}
  @callback save(Booking.t()) :: :ok | {:error, term()}
  @callback next_id() :: BookingId.t()
end

defmodule MyApp.Booking.TripRepository do
  alias MyApp.Booking.{DomainError, Trip, TripId}

  # Implementations lock the row (`lock: "FOR UPDATE"`) or check a version
  # column, so two concurrent confirmations cannot oversell the same trip.
  @callback find_by_id(TripId.t()) :: {:ok, Trip.t()} | {:error, DomainError.reason()}
  @callback save(Trip.t()) :: :ok | {:error, term()}
end
```

```elixir
# Infrastructure: the DB-backed schema is not the domain struct.
defmodule MyApp.Infra.BookingRecord do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: false}
  schema "bookings" do
    field :trip_id, :binary_id
    field :traveler_email, :string
    field :status, Ecto.Enum, values: [:draft, :confirmed, :cancelled]
    field :traveler_count, :integer
  end
end

defmodule MyApp.Infra.EctoBookingRepository do
  @behaviour MyApp.Booking.BookingRepository
  alias MyApp.Booking.{Booking, BookingId, TripId}
  alias MyApp.Infra.{BookingRecord, Repo}

  @impl true
  def find_by_id(%BookingId{value: id}) do
    case Repo.get(BookingRecord, id) do
      nil -> {:error, {:not_found, "booking #{id}"}}
      record -> {:ok, to_domain(record)}
    end
  end

  @impl true
  def save(%Booking{} = booking) do
    with {:ok, _record} <-
           Repo.insert(to_record(booking),
             on_conflict: {:replace_all_except, [:id]},
             conflict_target: :id
           ),
         do: :ok
  end

  @impl true
  def next_id, do: BookingId.new!(Ecto.UUID.generate())

  # Recorded events are not state: they are never persisted with the aggregate.
  defp to_record(%Booking{} = booking) do
    %BookingRecord{
      id: booking.id.value,
      trip_id: booking.trip_id.value,
      traveler_email: booking.traveler_email,
      status: booking.status,
      traveler_count: booking.traveler_count
    }
  end

  defp to_domain(%BookingRecord{} = record) do
    %Booking{
      id: BookingId.new!(record.id),
      trip_id: TripId.new!(record.trip_id),
      traveler_email: record.traveler_email,
      status: record.status,
      traveler_count: record.traveler_count
    }
  end
end
```

For unit tests, `Mox.defmock(BookingRepositoryMock, for: MyApp.Booking.BookingRepository)`
gives a process-scoped fake that keeps tests `async: true`.

## Domain Events

Past-tense business facts, one struct per event. Every event carries an
`event_id` (lets handlers detect retries) and `occurred_at`. The payload
carries IDs and plain facts, never the aggregate, so handlers can't act on a
stale or half-built copy of it.

The **struct module is the `type` discriminant**: match on
`%BookingConfirmed{}`, route on `%event_type{} = event`. A separate `:type`
field would duplicate the module and could disagree with it.

```elixir
defmodule MyApp.Booking.BookingConfirmed do
  alias MyApp.Booking.{Booking, BookingId, EventId, TripId}

  @enforce_keys [:event_id, :occurred_at, :aggregate_id, :payload]
  defstruct @enforce_keys

  @type payload :: %{
          booking_id: BookingId.t(),
          trip_id: TripId.t(),
          traveler_email: String.t(),
          traveler_count: pos_integer()
        }
  @type t :: %__MODULE__{
          event_id: String.t(),
          occurred_at: DateTime.t(),
          aggregate_id: BookingId.t(),
          payload: payload()
        }

  @spec new(Booking.t()) :: t()
  def new(%Booking{} = booking) do
    %__MODULE__{
      event_id: EventId.generate(),
      occurred_at: DateTime.utc_now(),
      aggregate_id: booking.id,
      payload: %{
        booking_id: booking.id,
        trip_id: booking.trip_id,
        traveler_email: booking.traveler_email,
        traveler_count: booking.traveler_count
      }
    }
  end
end

# MyApp.Booking.BookingCancelled has the same four fields, with payload
# %{booking_id: BookingId.t(), reason: String.t()}.

defmodule MyApp.Booking.DomainEvent do
  alias MyApp.Booking.{BookingCancelled, BookingConfirmed}

  @type t :: BookingConfirmed.t() | BookingCancelled.t()
end
```

Elixir has no UUID in the standard library. If Ecto is a dependency, use
`Ecto.UUID.generate/0`. Otherwise a version 4 UUID is a few lines over
`:crypto`:

```elixir
defmodule MyApp.Booking.EventId do
  @spec generate() :: String.t()
  def generate do
    <<a::48, _version::4, b::12, _variant::2, c::62>> = :crypto.strong_rand_bytes(16)

    <<a::48, 4::4, b::12, 2::2, c::62>>
    |> Base.encode16(case: :lower)
    |> hyphenate()
  end

  defp hyphenate(<<a::binary-8, b::binary-4, c::binary-4, d::binary-4, e::binary-12>>),
    do: Enum.join([a, b, c, d, e], "-")
end
```

The aggregate records events (`Booking.record/2` above) and the application
service takes them with `pull_events/1` after the transaction commits.

## Event Bus

Runs every handler in its own supervised task, isolates failures, and logs each
one. A raise, throw or exit inside a handler is caught in the task and turned
into `{:error, reason}`; a handler past the timeout is killed and comes back as
`{:exit, :timeout}`. Either way the other handlers run and `emit/2` returns
`:ok`. The bus walks every result, which is what keeps a failure visible.

```elixir
defmodule MyApp.UseCases.EventBus do
  require Logger

  @type handler :: (struct() -> :ok | {:error, term()})
  @type t :: %__MODULE__{
          supervisor: GenServer.server(),
          handlers: %{module() => [{atom(), handler()}]},
          timeout: timeout()
        }

  @enforce_keys [:supervisor]
  defstruct [:supervisor, handlers: %{}, timeout: 5_000]

  @spec new(GenServer.server(), keyword()) :: t()
  def new(supervisor, opts \\ []),
    do: %__MODULE__{supervisor: supervisor, timeout: Keyword.get(opts, :timeout, 5_000)}

  # Anonymous functions have no useful name, so each registration carries one.
  @spec on(t(), module(), atom(), handler()) :: t()
  def on(%__MODULE__{} = bus, event_type, name, handler)
      when is_atom(event_type) and is_atom(name) and is_function(handler, 1) do
    entry = {name, handler}
    %{bus | handlers: Map.update(bus.handlers, event_type, [entry], &(&1 ++ [entry]))}
  end

  @spec emit(t(), struct()) :: :ok
  def emit(%__MODULE__{} = bus, %event_type{} = event) do
    handlers = Map.get(bus.handlers, event_type, [])
    run = fn {_name, handler} -> run_isolated(handler, event) end

    bus.supervisor
    |> Task.Supervisor.async_stream_nolink(handlers, run,
      timeout: bus.timeout,
      on_timeout: :kill_task
    )
    # Results come back in handler order, so zipping pairs each with its name.
    |> Enum.zip(handlers)
    |> Enum.each(fn
      {{:ok, :ok}, _handler} -> :ok
      {{:ok, {:error, reason}}, {name, _}} -> log_failure(event, name, reason)
      {{:exit, reason}, {name, _}} -> log_failure(event, name, reason)
    end)
  end

  defp run_isolated(handler, event) do
    case handler.(event) do
      {:error, reason} -> {:error, reason}
      _ok -> :ok
    end
  catch
    kind, reason -> {:error, Exception.format(kind, reason, __STACKTRACE__)}
  end

  defp log_failure(%event_type{event_id: event_id}, name, reason) do
    Logger.error(
      "event handler #{name} failed for #{inspect(event_type)} #{event_id}: #{describe(reason)}",
      event_type: inspect(event_type),
      event_id: event_id,
      handler: name
    )
  end

  defp describe(reason) when is_binary(reason), do: reason
  defp describe(reason), do: inspect(reason)
end
```

The message repeats the handler and event ID because Logger metadata only
reaches the output when the formatter lists it
(`config :logger, :default_formatter, metadata: [:event_type, :event_id, :handler]`).
Tasks started by `Task.Supervisor` carry `$callers`, so Ecto sandbox and Mox
allowances follow the handler into its task.

The bus only runs **best-effort** handlers. Every side effect of a domain
event is classified once, in the composition root, so nobody has to infer from
comments whether a crash can lose it:

- `:durable` effects become Oban jobs inserted in the same transaction as the
  state change (see [Outbox and integration events](#outbox-and-integration-events)).
- `:best_effort` effects run on the in-process bus after commit and are lost
  if the node dies in between.

```elixir
# lib/my_app/application.ex: the bus needs a Task.Supervisor in the tree
children = [MyApp.Infra.Repo, {Task.Supervisor, name: MyApp.EventBus.TaskSupervisor}]

defmodule MyApp.Wiring do
  alias MyApp.Booking.BookingConfirmed
  alias MyApp.Infra.Handlers.TrackConfirmation
  alias MyApp.UseCases.EventBus

  # Every side effect of every domain event, classified once.
  # :durable     -> Oban job inserted in the use case's transaction (survives a crash)
  # :best_effort -> in-process handler after commit (lost if the node dies first)
  # Workers are named by string so infrastructure never references the
  # interface layer (MyApp.Workers).
  defp side_effects do
    %{
      BookingConfirmed => [
        {:send_confirmation_email, :durable, "MyApp.Workers.SendConfirmationEmail"},
        {:create_invoice, :durable, "MyApp.Workers.CreateInvoice"},
        {:track_confirmation, :best_effort, &TrackConfirmation.handle/1}
      ]
    }
  end

  @spec outbox_routes() :: %{module() => [String.t()]}
  def outbox_routes do
    for {event_type, effects} <- side_effects(), into: %{} do
      {event_type, for({_name, :durable, worker} <- effects, do: worker)}
    end
  end

  @spec event_bus() :: EventBus.t()
  def event_bus do
    bus = EventBus.new(MyApp.EventBus.TaskSupervisor, timeout: 5_000)

    for {event_type, effects} <- side_effects(),
        {name, :best_effort, handler} <- effects,
        reduce: bus do
      bus -> EventBus.on(bus, event_type, name, handler)
    end
  end
end

defmodule MyApp.Infra.Handlers.TrackConfirmation do
  alias MyApp.Booking.BookingConfirmed
  alias MyApp.Infra.AnalyticsClient

  # Best effort: a lost analytics event is acceptable, a slow one is not.
  @spec handle(BookingConfirmed.t()) :: :ok | {:error, term()}
  def handle(%BookingConfirmed{event_id: event_id, payload: payload}) do
    AnalyticsClient.track("booking_confirmed",
      event_id: event_id,
      booking_id: payload.booking_id.value,
      receive_timeout: 2_000
    )
  end
end
```

When the external system has no idempotency key, record `event_id` in a
`processed_events` table with a unique index, in the same transaction as the
handler's own write, and skip the event when the insert conflicts.

Every outbound call inside a handler needs its own timeout (Req's
`receive_timeout` inside `AccountingClient`); the bus timeout is the backstop,
not the plan. Awaited handlers add their latency to the use case; if that is
unacceptable, move the side effect to the outbox rather than spawning an
unsupervised process.

## Application Service

Orchestrates domain objects for one use case. Takes cross-cutting concerns in a
`ctx` map, dependencies in a `deps` map of modules (plus the bus), and
operation-specific `input`. Owns the transaction boundary and dispatches domain
events **after** commit. Returns a lazy `Stream` of notification events. Lives
in `MyApp.UseCases`, never in the domain.

```elixir
defmodule MyApp.UseCases.UnitOfWork do
  @callback run((-> {:ok, result} | {:error, reason})) :: {:ok, result} | {:error, reason}
            when result: term(), reason: term()
end

defmodule MyApp.Infra.EctoUnitOfWork do
  @behaviour MyApp.UseCases.UnitOfWork
  alias MyApp.Infra.Repo

  # {:error, reason} from the work rolls back; Ecto 3.13+ ships Repo.transact/2
  # with this same contract.
  @impl true
  def run(work) do
    Repo.transaction(fn ->
      case work.() do
        {:ok, result} -> result
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end
end
```

Notification events are **maps with a `:kind` key**, not tuples: fields are
named, and a match like `%{kind: :confirmed}` keeps working when a field is
added. Business failures are emitted as `%{kind: :failed, reason: reason}`
followed by the end of the stream, the streaming form of `{:error, reason}`.
Bugs and infrastructure crashes still raise out of the enumeration.

```elixir
defmodule MyApp.UseCases.ConfirmBooking do
  alias MyApp.Booking.{Booking, BookingId, DomainError, Trip}
  alias MyApp.UseCases.{EventBus, PaymentStep}

  @type ctx :: %{request_id: String.t()}
  @type deps :: %{
          bookings: module(),
          trips: module(),
          unit_of_work: module(),
          payments: module(),
          bus: EventBus.t()
        }
  @type input :: %{booking_id: BookingId.t()}
  @type event ::
          %{kind: :started, booking_id: BookingId.t()}
          | %{kind: :step_event, event: PaymentStep.event()}
          | %{kind: :confirmed, booking_id: BookingId.t(), seats_left: non_neg_integer()}
          | %{kind: :failed, booking_id: BookingId.t(), reason: DomainError.reason() | term()}
          | %{kind: :finished, booking_id: BookingId.t()}

  @spec run(ctx(), deps(), input()) :: Enumerable.t(event())
  def run(ctx, deps, %{booking_id: %BookingId{}} = input) do
    steps = [&start/1, &authorize_payment/1, &confirm/1, &dispatch/1, &finish/1]
    Stream.transform(steps, %{ctx: ctx, deps: deps, input: input}, &run_step/2)
  end

  defp run_step(_step, :halted), do: {:halt, :halted}

  defp run_step(step, state) do
    case step.(state) do
      {:cont, events, state} -> {events, state}
      {:halt, events} -> {events, :halted}
    end
  end

  defp start(state), do: {:cont, [%{kind: :started, booking_id: state.input.booking_id}], state}

  defp authorize_payment(%{deps: deps, input: input} = state) do
    {result, step_events} = PaymentStep.authorize(deps.payments, input.booking_id)
    events = Enum.map(step_events, &%{kind: :step_event, event: &1})

    case result do
      :ok -> {:cont, events, state}
      {:error, reason} -> {:halt, events ++ [failed(input, reason)]}
    end
  end

  # Seat reservation is the operation's real job, so it stays inside the
  # transaction; the side effects are handlers of BookingConfirmed.
  defp confirm(%{deps: deps, input: input} = state) do
    case deps.unit_of_work.run(fn -> reserve_and_confirm(deps, input.booking_id) end) do
      {:ok, {booking, trip}} -> {:cont, [], Map.merge(state, %{booking: booking, trip: trip})}
      {:error, reason} -> {:halt, [failed(input, reason)]}
    end
  end

  defp reserve_and_confirm(deps, booking_id) do
    with {:ok, booking} <- deps.bookings.find_by_id(booking_id),
         {:ok, trip} <- deps.trips.find_by_id(booking.trip_id),
         {:ok, booking} <- Booking.confirm(booking),
         {:ok, trip} <- Trip.reserve_seats(trip, booking.id, booking.traveler_count),
         :ok <- deps.trips.save(trip),
         :ok <- deps.bookings.save(booking) do
      {:ok, {booking, trip}}
    end
  end

  # Committed: the facts are real now. A rollback returns {:error, _} above, so
  # the confirmed struct and its events never reach this step.
  defp dispatch(%{deps: deps, booking: booking, trip: trip} = state) do
    {events, booking} = Booking.pull_events(booking)
    Enum.each(events, &EventBus.emit(deps.bus, &1))
    seats_left = Trip.available_seats(trip)
    confirmed = %{kind: :confirmed, booking_id: booking.id, seats_left: seats_left}
    {:cont, [confirmed], %{state | booking: booking}}
  end

  defp finish(state), do: {:cont, [%{kind: :finished, booking_id: state.input.booking_id}], state}

  defp failed(input, reason), do: %{kind: :failed, booking_id: input.booking_id, reason: reason}
end
```

The functional core makes "no events on rollback" structural: the events live
on the struct the transaction returns, and a rolled-back transaction returns no
struct.

**Laziness.** `run/3` does nothing until the caller enumerates, and every side
effect happens in the enumerating process (which is also where the Ecto
transaction lives). Two consequences:

- A stream is a recipe, not a result. Enumerating it twice runs the use case
  twice (two payment authorizations). Enumerate exactly once, for example
  `Enum.each(stream, &send_chunk(conn, &1))` in a Phoenix controller.
- A caller that halts early (`Enum.take(stream, 2)`) skips the remaining
  steps. That is the Elixir equivalent of cancellation, but it can leave a
  payment authorized without a confirmation. Use `Stream.resource/3` when a
  halted run needs cleanup: its `after` function runs on halt.

If nobody needs progress, `Enum.to_list(ConfirmBooking.run(...))` behind a
function that returns `{:ok, events}` or `{:error, reason}` is the simpler,
eager shape. Pick one per use case; don't expose both.

## Notification Events

### Callback Threading Pattern

Deep domain code emits topology-agnostic events through an `on_event` callback.
The orchestration layer wraps those callbacks to attach its own context before
re-emitting upward.

```elixir
# 1. Domain-level event: knows nothing about booking confirmation
defmodule MyApp.Booking.PaymentGateway do
  alias MyApp.Booking.BookingId

  @type event ::
          %{type: :authorization_requested, amount_minor: non_neg_integer()}
          | %{type: :authorized, authorization_id: String.t()}
          | %{type: :declined, reason: String.t()}

  @callback authorize(BookingId.t(), on_event :: (event() -> any())) ::
              :ok | {:error, {:payment_declined, String.t()}}
end

# 2. Step-level event: wraps the domain event with step context
defmodule MyApp.UseCases.PaymentStep do
  alias MyApp.Booking.{BookingId, PaymentGateway}

  @step_name "payment"

  @type event ::
          %{kind: :step_started, step_name: String.t()}
          | %{kind: :payment_event, step_name: String.t(), event: PaymentGateway.event()}
          | %{kind: :step_finished, step_name: String.t()}

  @spec authorize(module(), BookingId.t()) :: {:ok | {:error, term()}, [event()]}
  def authorize(gateway, %BookingId{} = booking_id) do
    ref = make_ref()
    caller = self()
    result = gateway.authorize(booking_id, fn event -> send(caller, {ref, event}) end)

    payment_events =
      for event <- drain(ref, []),
          do: %{kind: :payment_event, step_name: @step_name, event: event}

    events =
      [%{kind: :step_started, step_name: @step_name}] ++
        payment_events ++ [%{kind: :step_finished, step_name: @step_name}]

    {result, events}
  end

  defp drain(ref, acc) do
    receive do
      {^ref, event} -> drain(ref, [event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end

# 3. Application service event: wraps the step event (ConfirmBooking.event above)
```

The chain `PaymentEvent → on_event → ConfirmationStepEvent → ConfirmBookingEvent`
(here `PaymentGateway.event`, `PaymentStep.event`, `ConfirmBooking.event`) keeps
each layer ignorant of the layers above it.

The callback sends to the caller's mailbox, so it works even when the gateway
calls it from another process, and the step buffers until the gateway returns.
For live streaming, run the gateway in a `Task` and build the step's stream
with `Stream.resource/3` receiving those messages.

### Discriminant Conventions

- Use `kind` for stream/notification events (application service output,
  progress updates): maps with a `:kind` key.
- Use `type` for domain events and domain-level callback events. For domain
  events the struct module is the type; lightweight callback events are maps
  with a `:type` key.

## Outbox and integration events

When a side effect must survive a crash after commit, write it to an outbox
inside the same transaction and let a relay deliver it. The relay publishes an
**integration event**: a versioned contract mapped explicitly from the domain
event. It is a map with string keys, which is exactly what `JSON.encode!/1`
writes and what a consumer's `JSON.decode!/1` gets back.

```elixir
defmodule MyApp.UseCases.BookingConfirmedV1 do
  alias MyApp.Booking.BookingConfirmed

  @type t :: %{String.t() => String.t() | pos_integer()}

  @spec from_domain(BookingConfirmed.t()) :: t()
  def from_domain(%BookingConfirmed{} = event) do
    %{
      "type" => "booking.confirmed.v1",
      "event_id" => event.event_id,
      # ISO-8601: contracts don't carry DateTime structs
      "occurred_at" => DateTime.to_iso8601(event.occurred_at),
      "booking_id" => event.payload.booking_id.value,
      "traveler_count" => event.payload.traveler_count
    }
  end
end

defmodule MyApp.UseCases.Outbox do
  alias MyApp.UseCases.BookingConfirmedV1

  @callback append([BookingConfirmedV1.t()]) :: :ok | {:error, term()}
end

# OutboxRow: an Ecto schema on "outbox" (binary_id id, type, payload :map,
# inserted_at and sent_at :utc_datetime_usec).
defmodule MyApp.Infra.EctoOutbox do
  @behaviour MyApp.UseCases.Outbox
  alias MyApp.Infra.{OutboxRow, Repo}

  @impl true
  def append([]), do: :ok

  def append(events) do
    now = DateTime.utc_now()

    rows =
      for event <- events,
          do: %{id: event["event_id"], type: event["type"], payload: event, inserted_at: now}

    Repo.insert_all(OutboxRow, rows)
    :ok
  end
end
```

Inside the transaction, pull the events once and route them (`deps` gains an
`outbox` module):

```elixir
  defp reserve_and_confirm(deps, booking_id) do
    with {:ok, booking} <- deps.bookings.find_by_id(booking_id),
         {:ok, trip} <- deps.trips.find_by_id(booking.trip_id),
         {:ok, booking} <- Booking.confirm(booking),
         {:ok, trip} <- Trip.reserve_seats(trip, booking.id, booking.traveler_count),
         :ok <- deps.trips.save(trip),
         :ok <- deps.bookings.save(booking),
         {events, booking} = Booking.pull_events(booking),
         :ok <- deps.outbox.append(to_contracts(events)) do
      # dispatch/1 then emits `events` in process, after commit.
      {:ok, {booking, trip, events}}
    end
  end

  # The generator pattern skips events that have no integration contract.
  defp to_contracts(events),
    do: for(%BookingConfirmed{} = event <- events, do: BookingConfirmedV1.from_domain(event))
```

If the unit of work composes an `Ecto.Multi` instead of a function,
`Ecto.Multi.insert_all(multi, :outbox, OutboxRow, rows)` is the same append. A
separate relay (a GenServer polling with `FOR UPDATE SKIP LOCKED`, or a cron
job) reads unsent rows, publishes them, and marks them sent.

If the project already runs **Oban**, `Oban.insert/1` inside the same
transaction is the outbox: the job row commits or rolls back with the booking,
and Oban is the relay, with retries. Pass `event_id` in the job args and keep
the worker idempotent. The `:durable` entries of `MyApp.Wiring` say which
workers get a job:

```elixir
defmodule MyApp.Infra.ObanOutbox do
  # routes: MyApp.Wiring.outbox_routes(), passed in through the use case's deps
  @spec append([struct()], %{module() => [String.t()]}) :: :ok | {:error, term()}
  def append(events, routes) do
    jobs =
      for %event_type{} = event <- events,
          worker <- Map.get(routes, event_type, []),
          do: Oban.Job.new(%{"event" => to_contract(event)}, worker: worker, queue: :events)

    # Runs inside the use case's Repo.transaction, so the jobs commit with it.
    Oban.insert_all(jobs)
    :ok
  end

  defp to_contract(%MyApp.Booking.BookingConfirmed{} = event),
    do: MyApp.UseCases.BookingConfirmedV1.from_domain(event)
end
```

Why not ETS or DETS as a cheaper durable queue: neither is part of the Postgres
transaction. ETS dies with the node, and a DETS write lands either before the
commit (announcing a booking a rollback erases) or after it (the same crash
window as the in-process bus); its file also lives on one node's disk, which a
redeploy usually wipes. Only a write in the same transaction closes the gap.

Classify each new side effect when you add it: `:durable` for anything a
customer, an accountant or another service would notice missing (emails,
invoices, integration events), `:best_effort` for what only degrades
observability (analytics, dashboards, Slack pings). Don't pull the same events
twice: pull once and route.

## Ecto in the domain

Pragmatic rule: the domain may use Ecto as a **validation library**, never as
a persistence library.

- Allowed: `use Ecto.Schema` with `embedded_schema`, and `Ecto.Changeset` to
  cast and validate input. Embedded schemas never touch the database.
- Not allowed: `schema "table"` (DB-backed), `Repo` calls, `Ecto.Query`,
  `Ecto.Multi`, associations and preloads. Those live in `MyApp.Infra`, where
  repositories map records to domain structs (`to_domain/1`, `to_record/1`
  above). Keeping them apart lets the table shape change without touching the
  rules, and keeps `__meta__` and `%Ecto.Association.NotLoaded{}` out of
  domain structs.
- The unit of work (`Repo.transaction/1` or `Ecto.Multi`) sits behind the
  `UnitOfWork` behaviour in the application layer, so the domain never sees it.

Money as an embedded schema, when the input comes from forms or params and a
changeset is the error shape callers want:

```elixir
defmodule MyApp.Booking.Money do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  embedded_schema do
    field :amount_minor, :integer
    field :currency, :string
  end

  @spec new(map()) :: {:ok, %__MODULE__{}} | {:error, Ecto.Changeset.t()}
  def new(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:amount_minor, :currency])
    |> validate_required([:amount_minor, :currency])
    |> validate_number(:amount_minor, greater_than_or_equal_to: 0)
    |> update_change(:currency, &String.upcase(&1, :ascii))
    |> validate_format(:currency, ~r/^[A-Z]{3}$/)
    |> apply_action(:new)
  end
end
```

The tradeoffs: errors become changesets, not domain reasons (map them at the
boundary if callers expect `{:invalid, message}`), and `%Money{}` can be built
with nil fields because `@enforce_keys` doesn't apply, so `new/1` must be the
only way in. The plain struct above is the default; reach for the schema when
casting from external params is the main job.

## Fallbacks

- **Elixir 1.17 and older** have no `JSON` module: add `{:jason, "~> 1.4"}`,
  use `@derive {Jason.Encoder, only: [...]}`, `Jason.encode!/1` and
  `Jason.decode!/1`. `Enum.sum_by/2` is also missing: use
  `Enum.reduce(reservations, 0, &(&1.seats + &2))`.
- **Elixir before 1.20** infers fewer types, so struct mix-ups surface at
  runtime as `FunctionClauseError` instead of compile warnings. The code runs
  unchanged; add Dialyzer (`dialyxir`) to check the `@spec`s.
- **Elixir before 1.15** configures Logger metadata on the console backend:
  `config :logger, :console, metadata: [:event_type, :event_id, :handler]`.
