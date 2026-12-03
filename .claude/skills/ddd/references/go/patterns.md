# Go DDD Patterns

Domain and application code use the standard library only. No framework types
(`*gin.Context`, ORM models, `*sql.Tx`) cross into the domain.

The examples target **Go 1.27** (`go 1.27` in `go.mod`). Everything they use
exists since Go 1.25: generics, `iter.Seq2` and range-over-func,
`slices`/`maps` iterator helpers, `log/slog`, `context.WithoutCancel`,
`crypto/rand.Text`, `sync.WaitGroup.Go` and `t.Context()` in tests. See
[Fallbacks](#fallbacks) for older versions.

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
- [Fallbacks](#fallbacks)

## Project layout

```
internal/
├── domain/booking/   # value objects, entities, aggregates, events, repository interfaces
├── app/              # application services, event bus wiring, unit of work interface
├── infra/            # repository implementations, outbox relay, gateways, event handlers
└── transport/        # interface layer: HTTP handlers, CLI commands, queue consumers
cmd/server/           # composition root: builds infra, wires handlers, starts the server
```

Dependencies point inward: `transport` imports `app` (and domain types),
`infra` imports `app` and `domain`, `app` imports `domain`, `domain` imports
only the standard library. Only `cmd/` imports everything.

`internal/` stops other modules from importing these packages. One package per
bounded context under `domain/` keeps unexported fields private to the context.
Go rejects import cycles, so the domain can never import a package that imports
it; the ratchet test in [testing.md](testing.md#ratchet-test) checks the
direction of every edge between layers (for example `domain` importing a
helper under `infra/`, or a `transport` handler reaching into `infra/`).

## Domain errors

Sentinels say *what kind* of rule failed; `*DomainError` carries the message.
Callers use `errors.Is` for the kind and `errors.As` to tell a rejected business
rule from a bug. Business rules never panic.

```go
package booking

var (
	ErrInvalidValue       = errors.New("invalid value")
	ErrInvariantViolation = errors.New("invariant violation")
	ErrNotFound           = errors.New("not found")
)

// DomainError is a rejected business rule. Err is one of the sentinels above.
type DomainError struct {
	Err error
	Msg string
}

func (e *DomainError) Error() string { return e.Err.Error() + ": " + e.Msg }
func (e *DomainError) Unwrap() error { return e.Err }

func newError(sentinel error, format string, args ...any) error {
	return &DomainError{Err: sentinel, Msg: fmt.Sprintf(format, args...)}
}
```

## Value Object

Immutable, equality by value. Unexported fields, a validating constructor that
returns `(T, error)`, value receivers, and accessors instead of exported fields.
Money is stored in `int64` minor units: floating point loses cents.

```go
var currencyPattern = regexp.MustCompile(`^[A-Z]{3}$`)

type Money struct {
	amountMinor int64
	currency    string
}

func NewMoney(amountMinor int64, currency string) (Money, error) {
	if amountMinor < 0 {
		return Money{}, newError(ErrInvalidValue, "amount cannot be negative")
	}
	if !currencyPattern.MatchString(currency) {
		return Money{}, newError(ErrInvalidValue, "invalid currency: %q", currency)
	}
	return Money{amountMinor: amountMinor, currency: currency}, nil
}

func ZeroMoney(currency string) (Money, error) {
	return NewMoney(0, currency)
}

func (m Money) AmountMinor() int64 { return m.amountMinor }
func (m Money) Currency() string   { return m.currency }

func (m Money) Add(other Money) (Money, error) {
	if m.currency != other.currency {
		return Money{}, newError(ErrInvalidValue, "currency mismatch")
	}
	if other.amountMinor > math.MaxInt64-m.amountMinor {
		return Money{}, newError(ErrInvalidValue, "amount overflows")
	}
	return NewMoney(m.amountMinor+other.amountMinor, m.currency)
}

func (m Money) Multiply(factor float64) (Money, error) {
	scaled := math.Round(float64(m.amountMinor) * factor)
	if math.IsNaN(scaled) || scaled >= math.MaxInt64 {
		return Money{}, newError(ErrInvalidValue, "amount overflows")
	}
	return NewMoney(int64(scaled), m.currency)
}

func (m Money) Equal(other Money) bool {
	return m.amountMinor == other.amountMinor && m.currency == other.currency
}

type moneyJSON struct {
	AmountMinor int64  `json:"amountMinor"`
	Currency    string `json:"currency"`
}

func (m Money) MarshalJSON() ([]byte, error) {
	return json.Marshal(moneyJSON{AmountMinor: m.amountMinor, Currency: m.currency})
}

// UnmarshalJSON needs a pointer receiver. It goes through NewMoney, so a
// payload can't smuggle in a value the constructor would reject.
func (m *Money) UnmarshalJSON(data []byte) error {
	var raw moneyJSON
	if err := json.Unmarshal(data, &raw); err != nil {
		return err
	}
	parsed, err := NewMoney(raw.AmountMinor, raw.Currency)
	if err != nil {
		return err
	}
	*m = parsed
	return nil
}
```

The zero value `Money{}` bypasses the constructor (empty currency). Treat it as
"absent", never as a valid amount, and don't let it reach business logic.

Identifiers are value objects too. Distinct named types stop a `TripID` from
being passed where a `BookingID` is expected, since Go never converts between
named types implicitly. A plain conversion `BookingID("x")` still compiles, so
use the constructors at trust boundaries (HTTP input, decoded messages).

```go
type (
	BookingID string
	TripID    string
)

func NewBookingID(value string) (BookingID, error) {
	if value == "" {
		return "", newError(ErrInvalidValue, "booking ID cannot be empty")
	}
	return BookingID(value), nil
}

func NewTripID(value string) (TripID, error) {
	if value == "" {
		return "", newError(ErrInvalidValue, "trip ID cannot be empty")
	}
	return TripID(value), nil
}
```

## Entity

Has identity, state that changes over its life. ID assigned at creation.
Pointer receivers, unexported fields, and behaviour methods that return `error`
instead of setters.

```go
type BookingStatus string

const (
	StatusDraft     BookingStatus = "draft"
	StatusConfirmed BookingStatus = "confirmed"
	StatusCancelled BookingStatus = "cancelled"
)

type Booking struct {
	id            BookingID
	tripID        TripID
	travelerEmail string
	status        BookingStatus
	travelerCount int
	events        []DomainEvent
}

func NewBooking(id BookingID, tripID TripID, travelerEmail string) (*Booking, error) {
	if travelerEmail == "" {
		return nil, newError(ErrInvalidValue, "traveler email cannot be empty")
	}
	return &Booking{id: id, tripID: tripID, travelerEmail: travelerEmail, status: StatusDraft}, nil
}

func (b *Booking) ID() BookingID         { return b.id }
func (b *Booking) TripID() TripID        { return b.tripID }
func (b *Booking) TravelerEmail() string { return b.travelerEmail }
func (b *Booking) Status() BookingStatus { return b.status }
func (b *Booking) TravelerCount() int    { return b.travelerCount }

func (b *Booking) AddTraveler() error {
	if b.status != StatusDraft {
		return newError(ErrInvariantViolation, "cannot modify a non-draft booking")
	}
	b.travelerCount++
	return nil
}

func (b *Booking) Confirm() error {
	if b.status != StatusDraft {
		return newError(ErrInvariantViolation, "only draft bookings can be confirmed")
	}
	if b.travelerCount == 0 {
		return newError(ErrInvariantViolation, "cannot confirm a booking without travelers")
	}
	b.status = StatusConfirmed
	b.record(newBookingConfirmed(b))
	return nil
}

// PullEvents returns the recorded events and clears them, so they are dispatched once.
func (b *Booking) PullEvents() []DomainEvent {
	events := b.events
	b.events = nil
	return events
}

func (b *Booking) record(event DomainEvent) {
	b.events = append(b.events, event)
}
```

## Aggregate

Root entity controls all mutations. Children are reached only through the
root, and the root enforces the invariant across them: a trip never has more
reserved seats than its capacity.

```go
type Trip struct {
	id           TripID
	capacity     int
	pricePerSeat Money
	reservations map[BookingID]seatReservation
}

func NewTrip(id TripID, capacity int, pricePerSeat Money) (*Trip, error) {
	if capacity <= 0 {
		return nil, newError(ErrInvalidValue, "capacity must be positive")
	}
	return &Trip{
		id:           id,
		capacity:     capacity,
		pricePerSeat: pricePerSeat,
		reservations: map[BookingID]seatReservation{},
	}, nil
}

func (t *Trip) ID() TripID          { return t.id }
func (t *Trip) Capacity() int       { return t.capacity }
func (t *Trip) PricePerSeat() Money { return t.pricePerSeat }

// Reservations returns a copied snapshot sorted by booking ID. Mutating the
// slice can't touch the aggregate, and callers outside the package can read a
// seatReservation but never construct one.
func (t *Trip) Reservations() []seatReservation {
	return slices.SortedFunc(maps.Values(t.reservations), func(a, b seatReservation) int {
		return cmp.Compare(a.bookingID, b.bookingID)
	})
}

func (t *Trip) ReservedSeats() int {
	total := 0
	for _, r := range t.reservations {
		total += r.seats
	}
	return total
}

func (t *Trip) AvailableSeats() int { return t.capacity - t.ReservedSeats() }

func (t *Trip) ReserveSeats(bookingID BookingID, seats int) error {
	reservation, err := newSeatReservation(bookingID, seats)
	if err != nil {
		return err
	}
	requested := seats - t.reservations[bookingID].seats // zero value when absent
	if requested > t.AvailableSeats() {
		return newError(ErrInvariantViolation,
			"trip %s has %d seats left, %d requested", t.id, t.AvailableSeats(), requested)
	}
	t.reservations[bookingID] = reservation
	return nil
}

func (t *Trip) ReleaseSeats(bookingID BookingID) {
	delete(t.reservations, bookingID)
}

// seatReservation is an entity within the aggregate, not exported.
type seatReservation struct {
	bookingID BookingID
	seats     int
}

func newSeatReservation(bookingID BookingID, seats int) (seatReservation, error) {
	if seats <= 0 {
		return seatReservation{}, newError(ErrInvalidValue, "seats must be positive")
	}
	return seatReservation{bookingID: bookingID, seats: seats}, nil
}

func (r seatReservation) BookingID() BookingID { return r.bookingID }
func (r seatReservation) Seats() int           { return r.seats }
```

Returning an unexported type from an exported method trips linters such as
revive's `unexported-return`. Accept it here, or export a read-only snapshot
struct if the linter is enforced.

## Domain Service

Stateless operations that don't belong to a single entity.

```go
type TravelerTier string

const (
	TierStandard TravelerTier = "standard"
	TierPremium  TravelerTier = "premium"
)

type PricingService interface {
	PriceFor(booking *Booking, trip *Trip, tier TravelerTier) (Money, error)
}

type StandardPricingService struct{}

func (StandardPricingService) PriceFor(booking *Booking, trip *Trip, tier TravelerTier) (Money, error) {
	gross, err := trip.PricePerSeat().Multiply(float64(booking.TravelerCount()))
	if err != nil || tier != TierPremium {
		return gross, err
	}
	return gross.Multiply(0.9)
}
```

## Repository

Persistence abstraction for aggregate roots only (`Booking` and `Trip`, never
`seatReservation`). The interface lives in the domain; implementations live in
infrastructure. Repository methods take the unit of work's `Tx` so several
saves commit or roll back together. A missing aggregate is an error wrapping
`ErrNotFound`, not a `nil, nil` return.

```go
// Tx is the unit of work's transaction, opaque to the domain. Each
// infrastructure adapter type-asserts it to its own handle.
type Tx interface {
	ID() string
}

type BookingRepository interface {
	FindByID(ctx context.Context, tx Tx, id BookingID) (*Booking, error)
	Save(ctx context.Context, tx Tx, booking *Booking) error
	NextID() BookingID
}

type TripRepository interface {
	FindByID(ctx context.Context, tx Tx, id TripID) (*Trip, error)
	Save(ctx context.Context, tx Tx, trip *Trip) error
}
```

```go
package infra

// Implementation lives in the infrastructure layer
type InMemoryBookingRepository struct {
	mu       sync.Mutex
	bookings map[booking.BookingID]*booking.Booking
}

func NewInMemoryBookingRepository() *InMemoryBookingRepository {
	return &InMemoryBookingRepository{bookings: map[booking.BookingID]*booking.Booking{}}
}

func (r *InMemoryBookingRepository) FindByID(_ context.Context, _ booking.Tx, id booking.BookingID) (*booking.Booking, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	b, ok := r.bookings[id]
	if !ok {
		return nil, &booking.DomainError{Err: booking.ErrNotFound, Msg: "booking " + string(id)}
	}
	return b, nil
}

func (r *InMemoryBookingRepository) Save(_ context.Context, _ booking.Tx, b *booking.Booking) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.bookings[b.ID()] = b
	return nil
}

func (r *InMemoryBookingRepository) NextID() booking.BookingID {
	return booking.BookingID(rand.Text()) // crypto/rand; use a UUID library if IDs must be UUIDs
}

var _ booking.BookingRepository = (*InMemoryBookingRepository)(nil)
```

A SQL repository in `infra` can't set unexported fields. Give the domain one
exported `RestoreBooking(...) (*Booking, error)` that rebuilds an aggregate
from stored state and re-checks its invariants, and use it only from
repositories.

## Domain Events

Past-tense business facts. Every event carries an event ID (lets handlers
detect retries) and `OccurredAt`. The payload carries IDs and plain facts,
never the aggregate itself, and events are passed by value, so handlers can't
mutate it. `EventType()` is the `type` discriminant. The interface is sealed by
an unexported method, so only the domain package can add event types.

```go
type DomainEvent interface {
	EventType() string
	EventID() string
	OccurredAt() time.Time
	AggregateID() string
	domainEvent()
}

type eventMeta struct {
	eventID     string
	occurredAt  time.Time
	aggregateID string
}

func newEventMeta(aggregateID string) eventMeta {
	return eventMeta{eventID: rand.Text(), occurredAt: time.Now().UTC(), aggregateID: aggregateID}
}

func (m eventMeta) EventID() string       { return m.eventID }
func (m eventMeta) OccurredAt() time.Time { return m.occurredAt }
func (m eventMeta) AggregateID() string   { return m.aggregateID }
func (eventMeta) domainEvent()            {}

type BookingConfirmed struct {
	eventMeta
	BookingID     BookingID
	TripID        TripID
	TravelerEmail string
	TravelerCount int
}

func (BookingConfirmed) EventType() string { return "BookingConfirmed" }

type BookingCancelled struct {
	eventMeta
	BookingID BookingID
	Reason    string
}

func (BookingCancelled) EventType() string { return "BookingCancelled" }

func newBookingConfirmed(b *Booking) BookingConfirmed {
	return BookingConfirmed{
		eventMeta:     newEventMeta(string(b.id)),
		BookingID:     b.id,
		TripID:        b.tripID,
		TravelerEmail: b.travelerEmail,
		TravelerCount: b.travelerCount,
	}
}
```

The aggregate records events (`Booking.record` above) and the application
service pulls them with `PullEvents()` after the transaction commits.

## Event Bus

Runs every handler, isolates failures, and logs each one. Handlers run
**concurrently** with `sync.WaitGroup`: they are independent by design (two
steps that must run in order belong in one handler), so concurrency costs no
correctness and bounds the added latency by the slowest handler instead of the
sum. Each goroutine writes only its own slot of `errs`, so no mutex is needed,
and the loop after `Wait` is what keeps a failure visible. `recover` turns a
panic into an error instead of crashing the process. Go funcs have no reliable
names, so handlers are registered with one.

```go
package app

type Handler func(ctx context.Context, event booking.DomainEvent) error

type namedHandler struct {
	name   string
	handle Handler
}

// EventBus is wired once at the composition root; registering handlers while
// events are being emitted is not supported.
type EventBus struct {
	logger   *slog.Logger
	timeout  time.Duration
	handlers map[string][]namedHandler
}

func NewEventBus(logger *slog.Logger, timeout time.Duration) *EventBus {
	return &EventBus{logger: logger, timeout: timeout, handlers: map[string][]namedHandler{}}
}

// On registers a handler for the concrete event struct E (a value type such as
// booking.BookingConfirmed). Go methods can't take type parameters, hence a function.
func On[E booking.DomainEvent](bus *EventBus, name string, handle func(context.Context, E) error) {
	var zero E
	eventType := zero.EventType()
	bus.handlers[eventType] = append(bus.handlers[eventType], namedHandler{
		name: name,
		handle: func(ctx context.Context, event booking.DomainEvent) error {
			return handle(ctx, event.(E)) // safe: keyed by E's event type
		},
	})
}

// Emit runs every handler and waits for all of them. It returns nothing: a
// failed side effect must not fail the use case.
func (bus *EventBus) Emit(ctx context.Context, event booking.DomainEvent) {
	// The facts are committed: a client disconnecting must not cancel the side effects.
	ctx = context.WithoutCancel(ctx)
	handlers := bus.handlers[event.EventType()]
	errs := make([]error, len(handlers))
	var wg sync.WaitGroup
	for i, h := range handlers {
		wg.Go(func() { errs[i] = bus.run(ctx, h, event) })
	}
	wg.Wait()
	for i, err := range errs {
		if err != nil {
			bus.logger.ErrorContext(ctx, "event handler failed",
				slog.String("eventType", event.EventType()),
				slog.String("eventId", event.EventID()),
				slog.String("handler", handlers[i].name),
				slog.Any("err", err),
			)
		}
	}
}

func (bus *EventBus) run(ctx context.Context, h namedHandler, event booking.DomainEvent) (err error) {
	defer func() {
		if r := recover(); r != nil {
			err = fmt.Errorf("handler panicked: %v", r)
		}
	}()
	ctx, cancel := context.WithTimeout(ctx, bus.timeout)
	defer cancel()
	return h.handle(ctx, event)
}
```

```go
// cmd/server/main.go: handler names are what the logs report
bus := app.NewEventBus(logger, 5*time.Second)
app.On(bus, "sendConfirmationEmail", app.SendConfirmationEmail(services.Email))
app.On(bus, "createInvoice", app.CreateInvoice(services.Accounting))

func CreateInvoice(accounting AccountingGateway) func(context.Context, booking.BookingConfirmed) error {
	return func(ctx context.Context, event booking.BookingConfirmed) error {
		// Idempotent: the accounting gateway ignores a second call with the same key
		return accounting.CreateInvoice(ctx, InvoiceRequest{
			IdempotencyKey: event.EventID(),
			BookingID:      event.BookingID,
			TravelerCount:  event.TravelerCount,
		})
	}
}
```

The timeout only works if the handler passes `ctx` to every outbound call
(`http.NewRequestWithContext`, `db.QueryContext`); a handler that ignores `ctx`
blocks `Emit`. `recover` only catches panics on the handler's own goroutine,
so a handler that spawns goroutines must recover in them too. Awaited handlers
add their latency to the use case; if that is unacceptable, move the side
effect to the outbox rather than fire-and-forget.

## Application Service

Orchestrates domain objects for one use case. Takes `context.Context` first
(cancellation, deadlines, request-scoped values such as the request ID),
dependencies in a `Deps` struct, and operation-specific `Input`. Owns the
transaction boundary and dispatches domain events **after** commit. Returns an
`iter.Seq2[Event, error]` of typed progress events so callers can stream
results. Lives in the application layer, never in the domain.

```go
type UnitOfWork interface {
	Run(ctx context.Context, work func(tx booking.Tx) error) error
}

type ConfirmBookingDeps struct {
	Bookings   booking.BookingRepository
	Trips      booking.TripRepository
	UnitOfWork UnitOfWork
	Bus        *EventBus
	Payments   *PaymentStep
}

type ConfirmBookingInput struct {
	BookingID booking.BookingID
}

// ConfirmBookingEvent is a sealed notification event; Kind is its discriminant.
type ConfirmBookingEvent interface {
	Kind() string
	confirmBookingEvent()
}

type ConfirmBookingStarted struct{ BookingID booking.BookingID }
type ConfirmBookingStep struct{ Event ConfirmationStepEvent }
type ConfirmBookingConfirmed struct {
	BookingID booking.BookingID
	SeatsLeft int
}
type ConfirmBookingFinished struct{ BookingID booking.BookingID }

func (ConfirmBookingStarted) Kind() string   { return "started" }
func (ConfirmBookingStep) Kind() string      { return "stepEvent" }
func (ConfirmBookingConfirmed) Kind() string { return "confirmed" }
func (ConfirmBookingFinished) Kind() string  { return "finished" }

func (ConfirmBookingStarted) confirmBookingEvent()   {}
func (ConfirmBookingStep) confirmBookingEvent()      {}
func (ConfirmBookingConfirmed) confirmBookingEvent() {}
func (ConfirmBookingFinished) confirmBookingEvent()  {}

// ConfirmBooking streams progress events. An error is always the last element.
func ConfirmBooking(ctx context.Context, deps ConfirmBookingDeps, in ConfirmBookingInput) iter.Seq2[ConfirmBookingEvent, error] {
	return func(yield func(ConfirmBookingEvent, error) bool) {
		if !yield(ConfirmBookingStarted{BookingID: in.BookingID}, nil) {
			return
		}

		for event, err := range deps.Payments.Authorize(ctx, in.BookingID) {
			if err != nil {
				yield(nil, err)
				return
			}
			if !yield(ConfirmBookingStep{Event: event}, nil) {
				return
			}
		}

		// Seat reservation is the operation's real job, so it stays inside the
		// transaction; the side effects are handlers of BookingConfirmed.
		var b *booking.Booking
		var trip *booking.Trip
		err := deps.UnitOfWork.Run(ctx, func(tx booking.Tx) error {
			var err error
			if b, err = deps.Bookings.FindByID(ctx, tx, in.BookingID); err != nil {
				return err
			}
			if trip, err = deps.Trips.FindByID(ctx, tx, b.TripID()); err != nil {
				return err
			}
			if err := trip.ReserveSeats(b.ID(), b.TravelerCount()); err != nil {
				return err // ErrInvariantViolation when the trip is full
			}
			if err := b.Confirm(); err != nil {
				return err
			}
			if err := deps.Trips.Save(ctx, tx, trip); err != nil {
				return err
			}
			return deps.Bookings.Save(ctx, tx, b)
		})
		if err != nil {
			yield(nil, err)
			return
		}

		// Committed: the facts are real now. A rollback never reaches this line.
		for _, event := range b.PullEvents() {
			deps.Bus.Emit(ctx, event)
		}

		if !yield(ConfirmBookingConfirmed{BookingID: b.ID(), SeatsLeft: trip.AvailableSeats()}, nil) {
			return
		}
		yield(ConfirmBookingFinished{BookingID: b.ID()}, nil)
	}
}
```

Every `yield` that returns `false` means the consumer stopped (`break`, early
`return`), and the iterator must return without calling `yield` again, or the
runtime panics. A consumer that stops before the transaction abandons the use
case; once the transaction commits, dispatch runs before the next `yield`, so a
committed fact is always dispatched.

A SQL unit of work in `infra`; `errors.Join` keeps the rollback error without
hiding the original:

```go
func (u SQLUnitOfWork) Run(ctx context.Context, work func(tx booking.Tx) error) error {
	tx, err := u.DB.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	if err := work(sqlTx{Tx: tx, id: rand.Text()}); err != nil {
		return errors.Join(err, tx.Rollback())
	}
	return tx.Commit()
}
```

Consumers dispatch on the concrete type. Go has no exhaustiveness check for
type switches; linters such as `gochecksumtype` add one for sealed interfaces.

```go
for event, err := range app.ConfirmBooking(ctx, deps, in) {
	if err != nil {
		return err
	}
	switch e := event.(type) {
	case app.ConfirmBookingStep:
		sse.Send(e.Kind(), e.Event.Kind())
	case app.ConfirmBookingConfirmed:
		sse.Send(e.Kind(), strconv.Itoa(e.SeatsLeft))
	default:
		sse.Send(e.Kind(), "")
	}
}
```

## Notification Events

### Callback Threading Pattern

Deep domain code emits topology-agnostic events via `onEvent` callbacks. The
orchestration layer wraps those callbacks to attach its own context before
re-emitting upward.

```go
// 1. Domain-level event — knows nothing about booking confirmation
type PaymentEvent interface {
	EventType() string
	paymentEvent()
}

type PaymentAuthorizationRequested struct{ AmountMinor int64 }
type PaymentAuthorized struct{ AuthorizationID string }
type PaymentDeclined struct{ Reason string }

func (PaymentAuthorizationRequested) EventType() string { return "authorizationRequested" }
func (PaymentAuthorized) EventType() string             { return "authorized" }
func (PaymentDeclined) EventType() string               { return "declined" }

func (PaymentAuthorizationRequested) paymentEvent() {}
func (PaymentAuthorized) paymentEvent()             {}
func (PaymentDeclined) paymentEvent()               {}

// PaymentGateway calls onEvent synchronously, on the calling goroutine,
// before Authorize returns.
type PaymentGateway interface {
	Authorize(ctx context.Context, bookingID BookingID, onEvent func(PaymentEvent)) error
}
```

```go
// 2. Step-level event — wraps the domain event with step context (package app)
type ConfirmationStepEvent interface {
	Kind() string
	confirmationStepEvent()
}

type StepStarted struct{ StepName string }
type StepPaymentEvent struct {
	StepName string
	Event    booking.PaymentEvent
}
type StepFinished struct{ StepName string }

func (StepStarted) Kind() string      { return "stepStarted" }
func (StepPaymentEvent) Kind() string { return "paymentEvent" }
func (StepFinished) Kind() string     { return "stepFinished" }

func (StepStarted) confirmationStepEvent()      {}
func (StepPaymentEvent) confirmationStepEvent() {}
func (StepFinished) confirmationStepEvent()     {}

// 3. Application service event — wraps the step event (ConfirmBookingEvent above)
```

The chain `PaymentEvent → onEvent → ConfirmationStepEvent → ConfirmBookingEvent`
keeps each layer ignorant of layers above it.

Go needs no buffer to turn the callback into a stream:
calling `yield` inside the callback forwards each payment event live. The
callback must respect `yield` returning `false`: stop yielding, and cancel the
context so the gateway can stop early.

```go
type PaymentStep struct {
	gateway booking.PaymentGateway
}

func NewPaymentStep(gateway booking.PaymentGateway) *PaymentStep {
	return &PaymentStep{gateway: gateway}
}

func (s *PaymentStep) Authorize(ctx context.Context, bookingID booking.BookingID) iter.Seq2[ConfirmationStepEvent, error] {
	const stepName = "payment"
	return func(yield func(ConfirmationStepEvent, error) bool) {
		if !yield(StepStarted{StepName: stepName}, nil) {
			return
		}
		ctx, cancel := context.WithCancel(ctx)
		defer cancel()
		stopped := false
		err := s.gateway.Authorize(ctx, bookingID, func(event booking.PaymentEvent) {
			if stopped {
				return // yield must not be called again once it returned false
			}
			if !yield(StepPaymentEvent{StepName: stepName, Event: event}, nil) {
				stopped = true
				cancel() // tell the gateway the consumer is gone
			}
		})
		if stopped {
			return
		}
		if err != nil {
			yield(nil, err)
			return
		}
		yield(StepFinished{StepName: stepName}, nil)
	}
}
```

This relies on the gateway calling `onEvent` synchronously before `Authorize`
returns. If it calls back from its own goroutines, `yield` would run
concurrently or after the iterator finished: send the events through a channel
instead and `yield` them from the iterator's goroutine.

### Discriminant Conventions

- Use `Kind()` for stream/notification events (application service output,
  progress updates).
- Use `EventType()` for domain events and domain-level callback events.

## Outbox and integration events

When a side effect must survive a crash after commit, write it to an outbox
inside the same transaction and let a relay deliver it. The relay publishes an
**integration event**: a versioned contract mapped explicitly from the domain
event.

```go
const BookingConfirmedV1Type = "booking.confirmed.v1"

type BookingConfirmedV1 struct {
	Type          string `json:"type"`
	EventID       string `json:"eventId"`
	OccurredAt    string `json:"occurredAt"` // RFC 3339, contracts don't carry time.Time
	BookingID     string `json:"bookingId"`
	TravelerCount int    `json:"travelerCount"`
}

func ToIntegrationEvent(event booking.BookingConfirmed) BookingConfirmedV1 {
	return BookingConfirmedV1{
		Type:          BookingConfirmedV1Type,
		EventID:       event.EventID(),
		OccurredAt:    event.OccurredAt().UTC().Format(time.RFC3339),
		BookingID:     string(event.BookingID),
		TravelerCount: event.TravelerCount,
	}
}

type Outbox interface {
	Append(ctx context.Context, tx booking.Tx, events []BookingConfirmedV1) error
}

// appendToOutbox maps the domain events that leave the process and writes
// them in the caller's transaction.
func appendToOutbox(ctx context.Context, outbox Outbox, tx booking.Tx, events []booking.DomainEvent) error {
	var outgoing []BookingConfirmedV1
	for _, event := range events {
		if confirmed, ok := event.(booking.BookingConfirmed); ok {
			outgoing = append(outgoing, ToIntegrationEvent(confirmed))
		}
	}
	return outbox.Append(ctx, tx, outgoing)
}

// Inside UnitOfWork.Run, after saving the aggregates:
//	events = b.PullEvents()
//	if err := appendToOutbox(ctx, deps.Outbox, tx, events); err != nil {
//		return err
//	}
// A separate relay process reads unsent rows, publishes them, and marks them sent.
```

Choose per side effect: in-process handlers for best-effort effects (analytics,
Slack), the outbox for effects that must happen (invoice, confirmation email).
Don't pull the same events twice: if a use case needs both, pull once inside
the transaction, append to the outbox, and emit the same slice after commit.

## Fallbacks

Check the `go` directive in `go.mod`.

- **Go < 1.25**: no `sync.WaitGroup.Go`. Write `wg.Add(1)` then
  `go func() { defer wg.Done(); ... }()`.
- **Go < 1.24**: no `crypto/rand.Text`; use a UUID library or hex-encode
  `rand.Read` bytes. No `t.Context()` in tests; see
  [testing.md](testing.md#fallbacks).
- **Go < 1.23**: no `iter` package, range-over-func or `slices.SortedFunc` /
  `maps.Values`. Make the application service take a callback and return the
  final error, `func ConfirmBooking(ctx, deps, in, emit func(ConfirmBookingEvent) bool) error`,
  where `emit` returning `false` means stop. A channel also works, but needs a
  goroutine, explicit `close`, and a `ctx.Done()` select so an abandoned
  consumer doesn't leak the producer. Sort reservations with `sort.Slice`.
- **Go < 1.22**: loop variables are shared across iterations; copy them
  (`i, h := i, h`) before capturing them in the handler goroutine.
