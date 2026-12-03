# Go Testing Templates

Copy-pasteable templates for the test types required by each building block.
Tooling: the standard library **`testing`** package as the runner (`t.Run`
subtests, table-driven tests) and **`pgregory.net/rapid`** for property tests.
Don't use `testing/quick`: it is frozen and does not shrink failing inputs, so
a failure reports a huge random value instead of a minimal one. Native fuzzing
(`go test -fuzz`) complements rapid for parsers that take bytes or strings, but
it only accepts primitive arguments and doesn't model command sequences.

Place tests next to the source in an external test package (`package
booking_test`) so they exercise the exported API: `money_test.go`,
`money_property_test.go`. Integration tests live next to the application
service they wire, ratchet tests under `internal/architecture/`. Run everything
with `go test -race ./...`: the event bus runs handlers on goroutines.

## Contents

- [Property test: value object](#property-test-value-object)
- [Property test: aggregate invariants](#property-test-aggregate-invariants)
- [Event bus test](#event-bus-test)
- [Application service: no events on rollback](#application-service-no-events-on-rollback)
- [Ratchet test](#ratchet-test)
- [Common invariants to test](#common-invariants-to-test)
- [Fallbacks](#fallbacks)

## Property test: value object

```go
package booking_test

import (
	"encoding/json"
	"errors"
	"regexp"
	"testing"

	"example.com/travel/internal/domain/booking"
	"pgregory.net/rapid"
)

// Generators that produce valid domain inputs.
var (
	currencyGen = rapid.StringMatching(`^[A-Z]{3}$`)
	moneyGen    = rapid.Custom(func(t *rapid.T) booking.Money {
		m, err := booking.NewMoney(rapid.Int64Min(0).Draw(t, "amountMinor"), currencyGen.Draw(t, "currency"))
		if err != nil {
			t.Fatalf("generator produced invalid money: %v", err)
		}
		return m
	})
)

func TestMoneyRoundTripsThroughJSON(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		original := moneyGen.Draw(t, "money")
		data, err := json.Marshal(original)
		if err != nil {
			t.Fatalf("marshal: %v", err)
		}
		var roundTripped booking.Money
		if err := json.Unmarshal(data, &roundTripped); err != nil {
			t.Fatalf("unmarshal %s: %v", data, err)
		}
		if !roundTripped.Equal(original) {
			t.Fatalf("got %+v, want %+v", roundTripped, original)
		}
	})
}

func TestMoneyEqualityIsSymmetric(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		a, b := moneyGen.Draw(t, "a"), moneyGen.Draw(t, "b")
		if a.Equal(b) != b.Equal(a) {
			t.Fatalf("Equal is not symmetric for %+v and %+v", a, b)
		}
	})
}

type moneyInput struct {
	amountMinor int64
	currency    string
}

func TestNewMoneyRejectsInvalidInputs(t *testing.T) {
	// Expand these generators to match the domain's actual rejection rules.
	// int64 already rules out fractional amounts, so there is no case for them.
	validCurrency := regexp.MustCompile(`^[A-Z]{3}$`)
	invalidGen := rapid.OneOf(
		rapid.Custom(func(t *rapid.T) moneyInput {
			return moneyInput{rapid.Int64Max(-1).Draw(t, "amountMinor"), currencyGen.Draw(t, "currency")}
		}),
		rapid.Custom(func(t *rapid.T) moneyInput {
			currency := rapid.String().Filter(func(s string) bool { return !validCurrency.MatchString(s) })
			return moneyInput{rapid.Int64Min(0).Draw(t, "amountMinor"), currency.Draw(t, "currency")}
		}),
	)
	rapid.Check(t, func(t *rapid.T) {
		in := invalidGen.Draw(t, "input")
		_, err := booking.NewMoney(in.amountMinor, in.currency)
		var domainErr *booking.DomainError
		if !errors.As(err, &domainErr) || !errors.Is(err, booking.ErrInvalidValue) {
			t.Fatalf("NewMoney(%d, %q) = %v, want an ErrInvalidValue DomainError", in.amountMinor, in.currency, err)
		}
	})
}
```

Shadowing the outer `t` with `*rapid.T` inside the property is the rapid
idiom: it stops you from failing the outer test by accident, which would skip
shrinking.

## Property test: aggregate invariants

Generate random command sequences and check the invariant after every step.
`t.Repeat` runs a random sequence of the named actions and calls the `""`
action around each of them, so the invariants live there. Commands the
aggregate rejects are fine; the invariant must hold either way.

```go
func TestTripNeverReservesMoreSeatsThanCapacity(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		price, err := booking.NewMoney(1000, "EUR")
		if err != nil {
			t.Fatal(err)
		}
		trip, err := booking.NewTrip("t-1", rapid.IntRange(1, 20).Draw(t, "capacity"), price)
		if err != nil {
			t.Fatal(err)
		}
		// A small ID pool makes commands hit the same booking often.
		bookingIDGen := rapid.Custom(func(t *rapid.T) booking.BookingID {
			return booking.BookingID(fmt.Sprintf("b-%d", rapid.IntRange(1, 5).Draw(t, "n")))
		})

		t.Repeat(map[string]func(*rapid.T){
			"reserve": func(t *rapid.T) {
				err := trip.ReserveSeats(bookingIDGen.Draw(t, "bookingID"), rapid.IntRange(1, 10).Draw(t, "seats"))
				if err != nil && !errors.Is(err, booking.ErrInvariantViolation) {
					t.Fatalf("unexpected error: %v", err)
				}
			},
			"release": func(t *rapid.T) {
				trip.ReleaseSeats(bookingIDGen.Draw(t, "bookingID"))
			},
			"": func(t *rapid.T) {
				if trip.ReservedSeats() > trip.Capacity() {
					t.Fatalf("reserved %d seats on a trip of %d", trip.ReservedSeats(), trip.Capacity())
				}
				if trip.AvailableSeats() < 0 {
					t.Fatalf("available seats went negative: %d", trip.AvailableSeats())
				}
			},
		})
	})
}
```

## Event bus test

A failing handler must not stop the others, and its failure must be logged
with enough context to find it. The table covers both ways a handler fails: a
returned error and a panic. A JSON `slog` handler writing to a buffer makes the
logged fields easy to assert.

```go
func TestEventBusRunsEveryHandlerAndLogsTheOneThatFailed(t *testing.T) {
	tests := []struct {
		name    string
		failing func(context.Context, booking.BookingConfirmed) error
	}{
		{"returns an error", func(context.Context, booking.BookingConfirmed) error {
			return errors.New("accounting is down")
		}},
		{"panics", func(context.Context, booking.BookingConfirmed) error {
			panic("nil map write")
		}},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			event := aBookingConfirmedEvent(t)
			var logs bytes.Buffer
			bus := app.NewEventBus(slog.New(slog.NewJSONHandler(&logs, nil)), time.Second)
			var delivered []string

			app.On(bus, "failingHandler", tt.failing)
			app.On(bus, "recordingHandler", func(_ context.Context, e booking.BookingConfirmed) error {
				delivered = append(delivered, e.EventID())
				return nil
			})

			bus.Emit(t.Context(), event)

			if len(delivered) != 1 || delivered[0] != event.EventID() {
				t.Errorf("delivered = %v, want [%s]", delivered, event.EventID())
			}
			var record map[string]any
			if err := json.Unmarshal(logs.Bytes(), &record); err != nil {
				t.Fatalf("want exactly one JSON log line, got %q: %v", logs.String(), err)
			}
			want := map[string]any{
				"msg":       "event handler failed",
				"eventType": "BookingConfirmed",
				"eventId":   event.EventID(),
				"handler":   "failingHandler",
			}
			for key, value := range want {
				if record[key] != value {
					t.Errorf("log %s = %v, want %v", key, record[key], value)
				}
			}
		})
	}
}

// Events can only be built by the domain, so the fixture drives a real booking.
func aBookingConfirmedEvent(t *testing.T) booking.BookingConfirmed {
	t.Helper()
	b, err := booking.NewBooking("b-1", "t-1", "ada@example.com")
	if err != nil {
		t.Fatal(err)
	}
	if err := b.AddTraveler(); err != nil {
		t.Fatal(err)
	}
	if err := b.Confirm(); err != nil {
		t.Fatal(err)
	}
	return b.PullEvents()[0].(booking.BookingConfirmed)
}
```

Handler idempotency test: call the handler twice with the same event and assert
the side effect happened once (for example, one invoice for one `EventID()`).

## Application service: no events on rollback

Wire real collaborators (in-memory repositories, a real `EventBus`) and make
the transaction fail *after* the aggregate recorded its event. Failing the
commit is the sharpest version: the booking is confirmed in memory and holds a
`BookingConfirmed`, yet nothing may be dispatched.

```go
var errCommit = errors.New("commit failed")

// commitFails runs the work, then fails as a commit would.
type commitFails struct{}

func (commitFails) Run(_ context.Context, work func(booking.Tx) error) error {
	if err := work(testTx{}); err != nil {
		return err
	}
	return errCommit
}

func TestConfirmBookingDispatchesNoEventsWhenTheTransactionRollsBack(t *testing.T) {
	deps := newTestDeps(t)
	deps.UnitOfWork = commitFails{}
	var dispatched []string
	app.On(deps.Bus, "spy", func(_ context.Context, e booking.BookingConfirmed) error {
		dispatched = append(dispatched, e.EventID())
		return nil
	})
	bookingID := seedConfirmableBooking(t, deps) // draft booking, trip with free seats

	events, err := collect(app.ConfirmBooking(t.Context(), deps, app.ConfirmBookingInput{BookingID: bookingID}))

	if !errors.Is(err, errCommit) {
		t.Fatalf("err = %v, want %v", err, errCommit)
	}
	if len(dispatched) != 0 {
		t.Errorf("dispatched %v, want no events", dispatched)
	}
	for _, e := range events {
		if _, ok := e.(app.ConfirmBookingConfirmed); ok {
			t.Errorf("stream reported %q after a rollback", e.Kind())
		}
	}
}

// collect drains a stream into a slice and returns the error that ended it.
func collect[E any](seq iter.Seq2[E, error]) ([]E, error) {
	var events []E
	for event, err := range seq {
		if err != nil {
			return events, err
		}
		events = append(events, event)
	}
	return events, nil
}
```

Keep `collect`, `newTestDeps`, `seedConfirmableBooking` and `testTx` in a
shared `testsupport_test.go` so every application service test can assert on
the full event stream.

## Ratchet test

Enforces the dependency direction between all layers in a codebase that
already breaks it. Use **`golang.org/x/tools/go/packages`** to load the
module's import graph, map each package to a layer, and check every edge
against the allowed table. Assert the set of violations *equals* the pinned
list: a new violation fails, and a fixed one fails until removed, so the list
only shrinks. `packages.Load` shells out to `go list`, so the test needs the Go
toolchain at run time, which `go test` already implies.

```go
// internal/architecture/layers_test.go
package architecture_test

import (
	"maps"
	"slices"
	"strings"
	"testing"

	"golang.org/x/tools/go/packages"
)

// Package path prefix (relative to the module) -> layer.
var layers = map[string]string{
	"internal/domain":    "domain",
	"internal/app":       "application",
	"internal/infra":     "infrastructure",
	"internal/transport": "interface",
}

// Layers each layer may import besides itself.
var allowed = map[string][]string{
	"domain":         {},
	"application":    {"domain"},
	"infrastructure": {"domain", "application"},
	"interface":      {"application", "domain"},
}

// Outside the layers on purpose: the composition root and this test.
var exempt = []string{"cmd", "internal/architecture"}

// Third-party packages the domain must not import (persistence, transport).
var domainForbiddenExternal = []string{"database/sql", "net/http", "github.com/jackc/pgx"}

// Pinned ratchet: the exact set of violations allowed today.
// This list can only shrink — fixing a violation means removing it.
// Adding a new entry means you introduced a new boundary violation.
var pinned = []string{
	// "internal/transport/http -> internal/infra/postgres",
}

func TestDependenciesPointInward(t *testing.T) {
	cfg := &packages.Config{
		Mode: packages.NeedName | packages.NeedImports | packages.NeedModule,
		Dir:  "../..", // module root, relative to this test's package directory
	}
	pkgs, err := packages.Load(cfg, "./...")
	if err != nil {
		t.Fatal(err)
	}
	if packages.PrintErrors(pkgs) > 0 {
		t.Fatal("packages failed to load")
	}

	violations := map[string]bool{}
	for _, pkg := range pkgs {
		modulePath := pkg.Module.Path
		from := strings.TrimPrefix(pkg.PkgPath, modulePath+"/")
		if underAny(from, exempt) {
			continue
		}
		fromLayer, ok := layerOf(from)
		if !ok {
			t.Errorf("package %s is in no layer: add it to layers or exempt", from)
			continue
		}
		for importPath := range pkg.Imports {
			if fromLayer == "domain" && underAny(importPath, domainForbiddenExternal) {
				violations[from+" -> "+importPath] = true
				continue
			}
			if !strings.HasPrefix(importPath, modulePath+"/") {
				continue // standard library or third party
			}
			to := strings.TrimPrefix(importPath, modulePath+"/")
			toLayer, ok := layerOf(to)
			if !ok || toLayer == fromLayer || slices.Contains(allowed[fromLayer], toLayer) {
				continue
			}
			violations[from+" -> "+to] = true
		}
	}

	got := slices.Sorted(maps.Keys(violations))
	want := slices.Sorted(slices.Values(pinned))
	if !slices.Equal(got, want) {
		t.Errorf("Do not add new edges. Fix the import or move the code.\ngot:  %q\nwant: %q", got, want)
	}
}

func layerOf(path string) (string, bool) {
	for prefix, layer := range layers {
		if path == prefix || strings.HasPrefix(path, prefix+"/") {
			return layer, true
		}
	}
	return "", false
}

func underAny(path string, prefixes []string) bool {
	return slices.ContainsFunc(prefixes, func(p string) bool {
		return path == p || strings.HasPrefix(path, p+"/")
	})
}
```

An imported package that maps to no layer is skipped here because its own
package already fails the "in no layer" check. The config leaves `Tests`
false, so only production imports count; set `Tests: true` to hold test files
to the same rules.

## Common invariants to test

- **Round-trip**: `json.Unmarshal(json.Marshal(x))` equals `x`
- **Equality symmetry**: `a.Equal(b)` implies `b.Equal(a)`
- **Constructor rejection**: `NewX()` with invalid random inputs always returns
  an error matching the right sentinel
- **Idempotency**: applying an operation twice gives the same result as once
- **Monotonicity**: appending to a collection never shrinks it
- **Conservation**: reserving then releasing seats restores availability

## Fallbacks

- **Go < 1.24**: no `t.Context()`. Use `ctx, cancel :=
  context.WithCancel(context.Background())` and `t.Cleanup(cancel)`.
- **Go < 1.23**: no `iter.Seq2` or `slices.Sorted(maps.Keys(...))`. `collect`
  becomes a callback that appends to a slice; sort the violations with
  `sort.Strings`.
- Recent rapid releases follow recent Go versions; on an old toolchain, pin the
  newest rapid version whose `go.mod` your toolchain accepts.
