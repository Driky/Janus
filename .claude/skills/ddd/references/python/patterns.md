# Python DDD Patterns

The examples target **Python 3.14+** (deferred annotation evaluation, PEP 649 /
749), so forward references need neither quotes nor
`from __future__ import annotations`. They use PEP 695 generics and `type`
aliases, `typing.Self`, `typing.override`, `Protocol`, `Literal` unions and
`match`. They type-check under `pyright --strict` and `mypy --strict`. See
[Fallbacks](#fallbacks) for Python 3.11 (coe-backend).

## Contents

- [Project layout](#project-layout)
- [Choosing a persistence style](#choosing-a-persistence-style)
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

Framework-free package (strict style):

```
src/booking_app/
├── domain/booking/     # errors, money, ids, booking, trip, events, pricing, repositories (Protocols)
├── application/        # one module per use case, event bus, unit of work, payment step
├── infrastructure/     # repository implementations, outbox relay, gateways, event handlers
├── interface/          # entry points: HTTP routes, CLI commands, task/queue consumers
└── bootstrap.py        # composition root: builds infrastructure, wires use cases and handlers
```

Existing Django app (pragmatic style, see below):

```
bookings/               # one Django app per bounded context
├── models.py           # aggregates: fields + invariant methods + recorded events
├── values.py           # value objects (frozen dataclasses) and domain errors
├── events.py           # domain events
├── services.py         # application services: transaction.atomic + on_commit dispatch
├── handlers.py         # event handlers, wired once in apps.py ready()
├── tasks.py            # Celery tasks: thin, call a service
├── views.py, serializers.py, urls.py  # transport only: parse, call a service, render
└── apps.py             # composition root: ready() wires handlers to the bus
```

Layers in a Django app: `models.py`, `values.py` and `events.py` are the
domain; `services.py` is the application layer; `handlers.py` and gateway
modules (analytics, mail, outbox relay) are infrastructure; `views.py`,
`serializers.py`, `urls.py`, `tasks.py` and `admin.py` are the interface.

The interface is whatever the app exposes: HTML views with templates, a DRF
API, or both. When the UI is a separate project (Svelte, React, Tauri), the
interface layer is only the API views, serializers and URLs, and the
serializers are a contract with that project: write explicit serializers for
request and response shapes instead of a `ModelSerializer` with
`fields = "__all__"`, which publishes every model change as an API change.

In strict style inside a Django project, keep `bookings/domain/` free of Django
imports and treat `bookings/models.py` as infrastructure: the repository maps
those models to domain objects.

Dependencies point inward: `interface` imports `application` (and domain
types), `infrastructure` imports `application` and `domain`, `application`
imports `domain`, and `domain` imports nothing from the other layers or from
`django` (except `django.db` for models in the pragmatic style). Only the
composition root imports everything. Enforce the direction of every edge with
the ratchet test in [testing.md](testing.md#ratchet-test).

## Choosing a persistence style

- **Strict** (domain is plain classes and dataclasses, never imports `django`;
  an infrastructure repository maps ORM rows to and from domain objects): use
  it for framework-free Python and for complex or new bounded contexts,
  especially a service being extracted to run standalone.
- **Django-pragmatic** (the model is the aggregate root): use it for existing
  Django apps. Invariants live in model methods, never in views, serializers or
  signals. Value objects are frozen dataclasses mapped onto model fields.
  Events are recorded on the instance and dispatched with
  `transaction.on_commit`.
- Don't mix both styles in one bounded context.

The rest of this file uses the strict style. The pragmatic version of the same
booking example follows.

### Django-pragmatic style

```python
# bookings/models.py
from functools import cached_property

from django.db import models
from django.db.models import Sum

from bookings.events import BookingConfirmed, DomainEvent
from bookings.values import InvariantViolation, Money


class Trip(models.Model):
    capacity = models.PositiveIntegerField()
    price_amount_minor = models.PositiveBigIntegerField()
    price_currency = models.CharField(max_length=3)

    @property
    def price_per_seat(self) -> Money:  # value object over two columns
        return Money(self.price_amount_minor, self.price_currency)

    @price_per_seat.setter
    def price_per_seat(self, value: Money) -> None:
        self.price_amount_minor = value.amount_minor
        self.price_currency = value.currency

    def reserve_seats(self, booking: Booking, seats: int) -> None:
        """Call on a row locked with select_for_update(): the lock serializes reservations."""
        others = (
            SeatReservation.objects.filter(trip=self)
            .exclude(booking=booking)
            .aggregate(total=Sum("seats"))["total"]
            or 0
        )
        if others + seats > self.capacity:
            raise InvariantViolation(
                f"Trip {self.pk} has {self.capacity - others} seats left, {seats} requested"
            )
        SeatReservation.objects.update_or_create(
            trip=self, booking=booking, defaults={"seats": seats}
        )


class Booking(models.Model):
    class Status(models.TextChoices):
        DRAFT = "draft"
        CONFIRMED = "confirmed"
        CANCELLED = "cancelled"

    trip = models.ForeignKey(Trip, on_delete=models.PROTECT, related_name="bookings")
    traveler_email = models.EmailField()
    status = models.CharField(max_length=16, choices=Status.choices, default=Status.DRAFT)
    traveler_count = models.PositiveIntegerField(default=0)

    @cached_property
    def _events(self) -> list[DomainEvent]:  # avoids overriding Model.__init__
        return []

    def confirm(self) -> None:
        if self.status != Booking.Status.DRAFT:
            raise InvariantViolation("Only draft bookings can be confirmed")
        if self.traveler_count == 0:
            raise InvariantViolation("Cannot confirm a booking without travelers")
        self.status = Booking.Status.CONFIRMED
        self._events.append(
            BookingConfirmed(
                aggregate_id=str(self.pk),
                booking_id=self.pk,
                trip_id=self.trip_id,
                traveler_email=self.traveler_email,
                traveler_count=self.traveler_count,
            )
        )

    def pull_events(self) -> list[DomainEvent]:
        events = list(self._events)
        self._events.clear()
        return events


class SeatReservation(models.Model):  # child of the Trip aggregate: only Trip writes it
    trip = models.ForeignKey(Trip, on_delete=models.CASCADE, related_name="reservations")
    booking = models.OneToOneField(Booking, on_delete=models.CASCADE)
    seats = models.PositiveIntegerField()
```

```python
# bookings/services.py
from django.db import transaction


def confirm_booking(booking_id: int, *, bus: EventBus) -> Booking:
    with transaction.atomic():
        try:
            booking = Booking.objects.select_for_update().get(pk=booking_id)
        except Booking.DoesNotExist:
            raise NotFound(f"Booking not found: {booking_id}") from None
        # Locking the root serializes every seat change on this trip.
        trip = Trip.objects.select_for_update().get(pk=booking.trip_id)
        trip.reserve_seats(booking, booking.traveler_count)
        booking.confirm()
        booking.save(update_fields=["status"])
        events = booking.pull_events()
        # Runs only after the outermost atomic() commits; discarded on rollback.
        transaction.on_commit(lambda: _dispatch(bus, events))
    return booking


def _dispatch(bus: EventBus, events: list[DomainEvent]) -> None:
    for event in events:
        bus.emit(event)
```

- **Concurrency.** Without `select_for_update()` on `Trip`, two transactions
  can both read "1 seat left" and both reserve it. Every seat change goes
  through the locked root, so they serialize. Lock in a consistent order
  (booking, then trip) everywhere to avoid deadlocks. `select_for_update()`
  outside `atomic()` raises `TransactionManagementError`.
- **Bypasses.** `QuerySet.update()`, `bulk_update()`, and admin forms or
  signal handlers that assign fields directly all skip the model methods.
  Never write aggregate fields that way.
- When the caller needs progress events, make the service a generator like
  [`confirm_booking`](#application-service) below; the `atomic()` body stays
  the same.
- Events here carry the model's primary keys (`int`) instead of `BookingId`;
  the shape is otherwise the same as [Domain Events](#domain-events).
- A test for the `on_commit` behaviour is in
  [testing.md](testing.md#application-service-no-events-on-rollback).

## Domain errors

One base class lets callers separate rejected business rules from bugs. Raise
them from factories, `__post_init__` and behaviour methods.

```python
class DomainError(Exception):
    """A business rule rejected the operation. Anything else is a bug."""


class InvariantViolation(DomainError):
    """The change would break a rule the aggregate guarantees."""


class NotFound(DomainError):
    """The requested aggregate does not exist."""
```

## Value Object

Immutable, equality by value: a frozen, slotted dataclass validated in
`__post_init__`. `@dataclass(frozen=True)` generates `__eq__` that compares
fields (and only between instances of the exact same class) plus a matching
`__hash__`, so two `Money(500, "EUR")` are equal and usable as dict keys.
Every construction path runs `__post_init__`, including
`dataclasses.replace()` and `from_dict`. Money is stored in integer minor
units: floating point loses cents.

```python
import re
from dataclasses import dataclass
from decimal import ROUND_HALF_UP, Decimal
from typing import Self, TypedDict

_CURRENCY = re.compile(r"[A-Z]{3}")


class MoneyDict(TypedDict):
    amount_minor: int
    currency: str


@dataclass(frozen=True, slots=True)
class Money:
    amount_minor: int
    currency: str

    def __post_init__(self) -> None:
        # type() rather than isinstance(): bool is a subclass of int.
        if type(self.amount_minor) is not int:
            raise DomainError("Amount must be an integer number of minor units")
        if self.amount_minor < 0:
            raise DomainError("Amount cannot be negative")
        if type(self.currency) is not str or not _CURRENCY.fullmatch(self.currency):
            raise DomainError(f"Invalid currency: {self.currency!r}")

    @classmethod
    def zero(cls, currency: str) -> Self:
        return cls(0, currency)

    def add(self, other: Money) -> Money:
        self._assert_same_currency(other)
        return Money(self.amount_minor + other.amount_minor, self.currency)

    def multiply(self, factor: Decimal | int) -> Money:
        product = self.amount_minor * Decimal(factor)
        rounded = product.quantize(Decimal(1), rounding=ROUND_HALF_UP)
        return Money(int(rounded), self.currency)

    def to_dict(self) -> MoneyDict:
        return {"amount_minor": self.amount_minor, "currency": self.currency}

    @classmethod
    def from_dict(cls, data: MoneyDict) -> Self:
        return cls(data["amount_minor"], data["currency"])  # re-validates

    def _assert_same_currency(self, other: Money) -> None:
        if self.currency != other.currency:
            raise DomainError("Currency mismatch")
```

Pass factors as `Decimal("0.9")`, never `0.9`. The built-in `round()` rounds
half to even, so the rounding rule is spelled out with `ROUND_HALF_UP`. Use
`fullmatch`, not `match` with `$`: `$` also matches before a trailing newline.

Identifiers are value objects too. Use a frozen dataclass per ID rather than
`NewType`: `NewType("BookingId", str)` is erased at runtime, so it cannot
validate and anything typed `str` slips through with a cast. The dataclass
validates on every construction, and `BookingId("x") != TripId("x")` at
runtime as well as for the type checker. The cost is one small object per ID
and `.value` at the persistence boundary.

```python
from typing import override


@dataclass(frozen=True, slots=True)
class _Identifier:
    value: str

    def __post_init__(self) -> None:
        if not self.value:
            raise DomainError(f"{type(self).__name__} cannot be empty")

    @override
    def __str__(self) -> str:
        return self.value


@dataclass(frozen=True, slots=True)
class BookingId(_Identifier):
    pass


@dataclass(frozen=True, slots=True)
class TripId(_Identifier):
    pass
```

## Entity

Has identity, state that changes over its life. ID assigned at creation.
Behaviour lives on the entity, not in a service that pokes at attributes.
Python has no private constructor: repositories rehydrate through `__init__`,
application code starts a booking with `create()`. State sits in `_`-prefixed
attributes behind read-only properties.

```python
from typing import Literal, Self

type BookingStatus = Literal["draft", "confirmed", "cancelled"]


class Booking:
    def __init__(
        self,
        booking_id: BookingId,
        trip_id: TripId,
        traveler_email: str,
        *,
        status: BookingStatus = "draft",
        traveler_count: int = 0,
    ) -> None:
        self._id = booking_id
        self._trip_id = trip_id
        self._traveler_email = traveler_email
        self._status: BookingStatus = status
        self._traveler_count = traveler_count
        self._events: list[DomainEvent] = []

    @classmethod
    def create(cls, booking_id: BookingId, trip_id: TripId, traveler_email: str) -> Self:
        return cls(booking_id, trip_id, traveler_email)

    @property
    def id(self) -> BookingId:
        return self._id

    @property
    def status(self) -> BookingStatus:
        return self._status

    @property
    def traveler_count(self) -> int:
        return self._traveler_count

    # trip_id and traveler_email: read-only properties of the same shape

    def add_traveler(self) -> None:
        if self._status != "draft":
            raise InvariantViolation("Cannot modify a non-draft booking")
        self._traveler_count += 1

    def confirm(self) -> None:
        if self._status != "draft":
            raise InvariantViolation("Only draft bookings can be confirmed")
        if self._traveler_count == 0:
            raise InvariantViolation("Cannot confirm a booking without travelers")
        self._status = "confirmed"
        self._record(
            BookingConfirmed(
                aggregate_id=str(self._id),
                booking_id=self._id,
                trip_id=self._trip_id,
                traveler_email=self._traveler_email,
                traveler_count=self._traveler_count,
            )
        )

    def pull_events(self) -> list[DomainEvent]:
        """Return the recorded events and clear them, so they are dispatched once."""
        events, self._events = self._events, []
        return events

    def _record(self, event: DomainEvent) -> None:
        self._events.append(event)
```

## Aggregate

Root entity controls all mutations. Children are reached only through the
root, and the root enforces the invariant across them: a trip never has more
reserved seats than its capacity. `__init__` validates on rehydration too, and
takes plain seat counts so `_SeatReservation` stays private to the module.

```python
from collections.abc import Mapping


@dataclass(frozen=True, slots=True)
class _SeatReservation:
    """Entity inside the Trip aggregate, identified by its booking_id. Not exported."""

    booking_id: BookingId
    seats: int

    def __post_init__(self) -> None:
        if type(self.seats) is not int or self.seats <= 0:
            raise DomainError("Seats must be a positive integer")


class Trip:
    def __init__(
        self,
        trip_id: TripId,
        capacity: int,
        price_per_seat: Money,
        reservations: Mapping[BookingId, int] | None = None,
    ) -> None:
        if type(capacity) is not int or capacity <= 0:
            raise DomainError("Capacity must be a positive integer")
        self._id = trip_id
        self._capacity = capacity
        self._price_per_seat = price_per_seat
        self._reservations = {
            booking_id: _SeatReservation(booking_id, seats)
            for booking_id, seats in (reservations or {}).items()
        }
        if self.reserved_seats > capacity:
            raise InvariantViolation(f"Trip {trip_id} is overbooked")

    # id, capacity and price_per_seat are read-only properties like Booking's

    @property
    def reservations(self) -> tuple[_SeatReservation, ...]:
        return tuple(self._reservations.values())  # snapshot, not the live dict

    @property
    def reserved_seats(self) -> int:
        return sum(r.seats for r in self._reservations.values())

    @property
    def available_seats(self) -> int:
        return self._capacity - self.reserved_seats

    def reserve_seats(self, booking_id: BookingId, seats: int) -> None:
        existing = self._reservations.get(booking_id)
        requested = seats - (existing.seats if existing else 0)
        if requested > self.available_seats:
            raise InvariantViolation(
                f"Trip {self._id} has {self.available_seats} seats left, {requested} requested"
            )
        self._reservations[booking_id] = _SeatReservation(booking_id, seats)

    def release_seats(self, booking_id: BookingId) -> None:
        self._reservations.pop(booking_id, None)
```

## Domain Service

Stateless operations that don't belong to a single entity. The interface is a
`Protocol`; subclassing it explicitly makes the type checker verify the
implementation where it is defined, and `@override` catches a renamed method.

```python
from typing import Protocol, override

type TravelerTier = Literal["standard", "premium"]


class PricingService(Protocol):
    def price_for(self, booking: Booking, trip: Trip, tier: TravelerTier) -> Money: ...


class StandardPricingService(PricingService):
    _PREMIUM_FACTOR = Decimal("0.9")

    @override
    def price_for(self, booking: Booking, trip: Trip, tier: TravelerTier) -> Money:
        gross = trip.price_per_seat.multiply(booking.traveler_count)
        return gross.multiply(self._PREMIUM_FACTOR) if tier == "premium" else gross
```

## Repository

Persistence abstraction for aggregate roots only (`Booking` and `Trip`, never
`_SeatReservation`). The `Protocol` lives in the domain; implementations live
in infrastructure. Repository methods take the unit of work's transaction so
several saves commit or roll back together. In asyncio codebases the same
methods are `async def`.

```python
class Transaction(Protocol):
    @property
    def id(self) -> str: ...


class BookingRepository(Protocol):
    def find_by_id(self, booking_id: BookingId, tx: Transaction | None = None) -> Booking | None: ...
    def save(self, booking: Booking, tx: Transaction | None = None) -> None: ...
    def next_id(self) -> BookingId: ...


class TripRepository(Protocol):
    def find_by_id(self, trip_id: TripId, tx: Transaction | None = None) -> Trip | None: ...
    def save(self, trip: Trip, tx: Transaction | None = None) -> None: ...


# Implementation lives in the infrastructure layer; it satisfies the Protocol structurally
class InMemoryBookingRepository:
    def __init__(self) -> None:
        self._bookings: dict[BookingId, Booking] = {}

    def find_by_id(self, booking_id: BookingId, tx: Transaction | None = None) -> Booking | None:
        return self._bookings.get(booking_id)

    def save(self, booking: Booking, tx: Transaction | None = None) -> None:
        self._bookings[booking.id] = booking

    def next_id(self) -> BookingId:
        return BookingId(str(uuid4()))
```

A Django-backed implementation reads `models.Booking` rows and returns domain
`Booking` objects (and the reverse in `save`); no ORM object leaves it.

## Domain Events

Past-tense business facts. Every event carries an `event_id` (lets handlers
detect retries) and `occurred_at` (timezone-aware UTC). The fields are IDs and
plain facts, never the aggregate, so handlers can't mutate it. `type` is the
discriminant: a `Literal` field with `init=False`, so nobody can pass a wrong
value. `kw_only=True` lets the defaulted metadata fields sit in a base class.

```python
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Literal
from uuid import uuid4


def _new_event_id() -> str:
    return str(uuid4())


def _utc_now() -> datetime:
    return datetime.now(UTC)


@dataclass(frozen=True, slots=True, kw_only=True)
class _EventMetadata:
    aggregate_id: str
    event_id: str = field(default_factory=_new_event_id)
    occurred_at: datetime = field(default_factory=_utc_now)


@dataclass(frozen=True, slots=True, kw_only=True)
class BookingConfirmed(_EventMetadata):
    booking_id: BookingId
    trip_id: TripId
    traveler_email: str
    traveler_count: int
    type: Literal["BookingConfirmed"] = field(default="BookingConfirmed", init=False)


@dataclass(frozen=True, slots=True, kw_only=True)
class BookingCancelled(_EventMetadata):
    booking_id: BookingId
    reason: str
    type: Literal["BookingCancelled"] = field(default="BookingCancelled", init=False)


type DomainEvent = BookingConfirmed | BookingCancelled
```

Consumers branch with `match`. Use keyword class patterns (`kw_only` fields
are not in `__match_args__`) and end with `assert_never` so adding an event
type breaks the type check until every consumer handles it.

```python
from typing import assert_never


def describe(event: DomainEvent) -> str:
    match event:
        case BookingConfirmed(booking_id=booking_id, traveler_count=count):
            return f"{booking_id} confirmed for {count} travelers"
        case BookingCancelled(booking_id=booking_id, reason=reason):
            return f"{booking_id} cancelled: {reason}"
        case _:
            assert_never(event)
```

The aggregate records events (`Booking._record` above) and the application
service pulls them with `pull_events()` after the transaction commits.

## Event Bus

Use the sync bus in sync codebases (Django, Celery) and the async bus in
asyncio codebases. Both run every handler, isolate failures and log each one
with the event type, event ID and handler name.

```python
import logging
from collections.abc import Callable
from typing import Any

logger = logging.getLogger(__name__)

type Handler[E] = Callable[[E], None]


class EventBus:
    def __init__(self) -> None:
        self._handlers: dict[type[object], list[Handler[Any]]] = {}

    def on[E: DomainEvent](self, event_type: type[E], handler: Handler[E]) -> None:
        self._handlers.setdefault(event_type, []).append(handler)

    def emit(self, event: DomainEvent) -> None:
        for handler in self._handlers.get(type(event), []):
            try:
                handler(event)
            except Exception:  # KeyboardInterrupt and SystemExit still propagate
                logger.exception("event handler failed", extra=log_fields(event, handler))


def log_fields(event: DomainEvent, handler: object) -> dict[str, str]:
    # getattr: functools.partial and callable objects have no __qualname__
    name = getattr(handler, "__qualname__", repr(handler))
    return {"event_type": event.type, "event_id": event.event_id, "handler": name}
```

The async bus settles all handlers with `asyncio.gather(...,
return_exceptions=True)`. That call never raises for a handler failure: it
returns the exception in the results list, so the loop over results is what
keeps a failure visible. The `_call` wrapper turns a handler that raises before
returning its awaitable into a failed result. Don't use `asyncio.TaskGroup`
here: the first failure cancels the sibling handlers.

```python
import asyncio
from collections.abc import Awaitable

type AsyncHandler[E] = Callable[[E], Awaitable[None]]


class AsyncEventBus:
    # __init__ and on() as in EventBus, with AsyncHandler

    async def emit(self, event: DomainEvent) -> None:
        handlers = self._handlers.get(type(event), [])
        results = await asyncio.gather(
            *(_call(handler, event) for handler in handlers), return_exceptions=True
        )
        for handler, result in zip(handlers, results, strict=True):
            if isinstance(result, BaseException):
                logger.error(
                    "event handler failed", exc_info=result, extra=log_fields(event, handler)
                )


async def _call[E](handler: AsyncHandler[E], event: E) -> None:
    await handler(event)
```

```python
# composition root: handler names end up in the logs, so name them
bus = EventBus()
bus.on(BookingConfirmed, send_confirmation_email(services.email))
bus.on(BookingConfirmed, create_invoice(services.accounting))


def create_invoice(accounting: AccountingGateway) -> Handler[BookingConfirmed]:
    def create_invoice(event: BookingConfirmed) -> None:
        # Idempotent: the accounting gateway ignores a second call with the same key
        accounting.create_invoice(
            idempotency_key=event.event_id,
            booking_id=str(event.booking_id),
            traveler_count=event.traveler_count,
        )

    return create_invoice
```

Every outbound call inside a handler needs a timeout: `requests` and `httpx`
take `timeout=`, asyncio code wraps calls in `async with asyncio.timeout(5):`.
Handlers add their latency to the use case; if that is unacceptable, move the
side effect to the outbox rather than fire-and-forget.

## Application Service

Orchestrates domain objects for one use case. Takes cross-cutting concerns in a
`Context`, dependencies in a `Deps` dataclass, and the operation-specific
`input_` (trailing underscore per PEP 8, `input` is a builtin). Owns the
transaction boundary and dispatches domain events **after** commit. Yields
typed progress events. Lives in the application layer, never in the domain.

```python
from collections.abc import Iterator
from contextlib import AbstractContextManager


@dataclass(frozen=True, slots=True)
class Context:
    request_id: str


class UnitOfWork(Protocol):
    # The scope commits on normal exit and rolls back on an exception. The
    # second type argument (None, not bool) says it never swallows errors.
    def begin(self) -> AbstractContextManager[Transaction, None]: ...


@dataclass(frozen=True, slots=True, kw_only=True)
class ConfirmBookingDeps:
    bookings: BookingRepository
    trips: TripRepository
    unit_of_work: UnitOfWork
    bus: EventBus
    payments: PaymentStep


@dataclass(frozen=True, slots=True)
class ConfirmBookingInput:
    booking_id: BookingId


def confirm_booking(
    ctx: Context, deps: ConfirmBookingDeps, input_: ConfirmBookingInput
) -> Iterator[ConfirmBookingEvent]:
    yield Started(input_.booking_id)

    for step_event in deps.payments.authorize(ctx, input_.booking_id):
        yield StepEvent(step_event)

    # Seat reservation is the operation's real job, so it stays inside the
    # transaction; the side effects are handlers of BookingConfirmed.
    with deps.unit_of_work.begin() as tx:
        booking = deps.bookings.find_by_id(input_.booking_id, tx)
        if booking is None:
            raise NotFound(f"Booking not found: {input_.booking_id}")
        trip = deps.trips.find_by_id(booking.trip_id, tx)
        if trip is None:
            raise NotFound(f"Trip not found: {booking.trip_id}")

        trip.reserve_seats(booking.id, booking.traveler_count)  # raises when full
        booking.confirm()
        deps.trips.save(trip, tx)
        deps.bookings.save(booking, tx)

    # Committed: the facts are real now. A rollback never reaches this line.
    for domain_event in booking.pull_events():
        deps.bus.emit(domain_event)

    yield Confirmed(booking.id, seats_left=trip.available_seats)
    yield Finished(booking.id)
```

A generator is lazy: calling `confirm_booking(...)` runs nothing until the
caller iterates, and a caller that stops early never reaches the transaction.
A Django view or Celery task must drain it (`for event in ...`, `list(...)`,
or a `StreamingHttpResponse`). A `begin()` built with `@contextmanager` is
typed as possibly swallowing exceptions (`__exit__` returns `bool | None`), so
it doesn't satisfy `UnitOfWork`; write a small class whose `__exit__` returns
`None`, or wrap `transaction.atomic()`, which already does.

The asyncio variant differs only in the awaits. Wrap early-exiting consumers in
`contextlib.aclosing()` so the generator's cleanup runs.

```python
async def confirm_booking(
    ctx: Context, deps: AsyncConfirmBookingDeps, input_: ConfirmBookingInput
) -> AsyncIterator[ConfirmBookingEvent]:
    yield Started(input_.booking_id)
    async for step_event in deps.payments.authorize(ctx, input_.booking_id):
        yield StepEvent(step_event)
    # begin() returns AbstractAsyncContextManager[Transaction, None]
    async with deps.unit_of_work.begin() as tx:
        ...  # same body as above, with `await` on every repository call
    for domain_event in booking.pull_events():
        await deps.bus.emit(domain_event)
    ...  # same final yields
```

## Notification Events

Frozen dataclasses with a `kind: Literal[...]` discriminant, combined in a
`type` union. String values use snake_case.

```python
@dataclass(frozen=True, slots=True)
class Started:
    booking_id: BookingId
    kind: Literal["started"] = field(default="started", init=False)


@dataclass(frozen=True, slots=True)
class Confirmed:
    booking_id: BookingId
    seats_left: int
    kind: Literal["confirmed"] = field(default="confirmed", init=False)


# Same shape: StepEvent(event: ConfirmationStepEvent), kind "step_event";
#             Finished(booking_id: BookingId), kind "finished".
type ConfirmBookingEvent = Started | StepEvent | Confirmed | Finished
```

### Callback Threading Pattern

Deep domain code emits topology-agnostic events via `on_event` callbacks. The
orchestration layer wraps those callbacks to attach its own context before
re-emitting upward.

```python
# 1. Domain-level event: knows nothing about booking confirmation
@dataclass(frozen=True, slots=True)
class AuthorizationRequested:
    amount_minor: int
    type: Literal["authorization_requested"] = field(default="authorization_requested", init=False)


# Same shape: Authorized(authorization_id: str), Declined(reason: str)
type PaymentEvent = AuthorizationRequested | Authorized | Declined


class PaymentGateway(Protocol):
    def authorize(self, booking_id: BookingId, on_event: Callable[[PaymentEvent], None]) -> None: ...


# 2. Step-level event: wraps the domain event with step context
@dataclass(frozen=True, slots=True)
class PaymentEventEmitted:
    step_name: str
    event: PaymentEvent
    kind: Literal["payment_event"] = field(default="payment_event", init=False)


# Same shape: StepStarted(step_name: str), StepFinished(step_name: str)
type ConfirmationStepEvent = StepStarted | PaymentEventEmitted | StepFinished

# 3. Application service event: wraps the step event (ConfirmBookingEvent above)
```

The chain `PaymentEvent → on_event → ConfirmationStepEvent → ConfirmBookingEvent`
keeps each layer ignorant of layers above it. `PaymentStep` turns the callback
API into the iterator the application service consumes; keep it in the
application layer:

```python
class PaymentStep:
    def __init__(self, gateway: PaymentGateway) -> None:
        self._gateway = gateway

    def authorize(self, ctx: Context, booking_id: BookingId) -> Iterator[ConfirmationStepEvent]:
        step_name = "payment"
        buffered: list[PaymentEvent] = []
        yield StepStarted(step_name)
        self._gateway.authorize(booking_id, buffered.append)
        for event in buffered:
            yield PaymentEventEmitted(step_name, event)
        yield StepFinished(step_name)
```

This version buffers until the gateway returns. In asyncio code, stream live
through an `asyncio.Queue`: run the gateway in a task whose `on_event` is
`queue.put_nowait`, put a `None` sentinel in a `finally`, `yield` until the
sentinel, then `await` the task so a gateway failure re-raises.

### Discriminant Conventions

- Use `kind` for stream/notification events (application service output,
  progress updates).
- Use `type` for domain events and domain-level callback events.

## Outbox and integration events

When a side effect must survive a crash after commit, write it to an outbox
inside the same transaction and let a relay deliver it. The relay publishes an
**integration event**: a versioned contract mapped explicitly from the domain
event. A `TypedDict` fits: it is already the JSON shape.

```python
from typing import TypedDict


class BookingConfirmedV1(TypedDict):
    type: Literal["booking.confirmed.v1"]
    event_id: str
    occurred_at: str  # ISO-8601: contracts don't carry datetime objects
    booking_id: str
    traveler_count: int


def to_integration_event(event: BookingConfirmed) -> BookingConfirmedV1:
    return {
        "type": "booking.confirmed.v1",
        "event_id": event.event_id,
        "occurred_at": event.occurred_at.isoformat(),
        "booking_id": str(event.booking_id),
        "traveler_count": event.traveler_count,
    }


class Outbox(Protocol):
    def append(self, tx: Transaction, events: Sequence[BookingConfirmedV1]) -> None: ...


# Inside `with deps.unit_of_work.begin() as tx:`, after saving the aggregates:
#     deps.outbox.append(tx, [
#         to_integration_event(e) for e in booking.pull_events()
#         if isinstance(e, BookingConfirmed)
#     ])
# A separate relay reads unsent rows, publishes them, and marks them sent.
```

In Django, the outbox is a model (`type`, `payload` JSONField, `created_at`,
`sent_at` nullable) whose row is inserted inside the same
`transaction.atomic()` as the state change. The relay is a management command
or periodic Celery task that claims rows with
`select_for_update(skip_locked=True)`. A Celery task enqueued with
`transaction.on_commit(lambda: task.delay(...))` (or Celery's
`delay_on_commit`) is **not** crash-safe: the broker publish happens after
commit, the same window as in-process dispatch. A must-happen effect needs the
outbox row or a database-backed queue.

Choose per side effect: in-process handlers for best-effort effects (analytics,
Slack), the outbox for effects that must happen (invoice, confirmation email).
Don't pull the same events twice: if a use case needs both, pull once and route.

## Fallbacks

coe-backend runs **Python 3.11** (Django 5.2, Celery). Everything above works
there with these substitutions; `typing.Self`, `assert_never`, `datetime.UTC`,
`asyncio.timeout`, `match` and `dataclass(slots=True, kw_only=True)` are
already available on 3.11.

- **Forward references.** Before 3.14, annotations are evaluated at definition
  time, so `def add(self, other: Money) -> Money` inside `Money`, or
  `reserve_seats(self, booking: Booking, ...)` above the `Booking` model,
  raises `NameError` at import. Put `from __future__ import annotations` at the
  top of every module (or quote the names).
- **`type` aliases (PEP 695, 3.12).** Use `TypeAlias` and define the alias
  after the classes it names:
  `DomainEvent: TypeAlias = BookingConfirmed | BookingCancelled`.
- **Generic functions and aliases (PEP 695, 3.12).** Use module-level
  `TypeVar`s:

  ```python
  E = TypeVar("E")
  EventT = TypeVar("EventT", bound=DomainEvent)
  Handler: TypeAlias = Callable[[E], None]

  def on(self, event_type: type[EventT], handler: Handler[EventT]) -> None: ...
  async def _call(handler: AsyncHandler[E], event: E) -> None: ...
  ```

  Generic classes (`class Foo[T]:`) become `class Foo(Generic[T]):`.
- **`typing.override` (3.12).** `from typing_extensions import override`
  (add `typing_extensions` as a direct dependency).
- **`AbstractContextManager[Transaction, None]`.** The second argument comes
  from typeshed, not the runtime, so it type-checks against 3.11; with the
  `__future__` import it is never evaluated.
- **Slotted dataclasses.** On 3.11, zero-argument `super()` fails inside
  methods of a `slots=True` dataclass (the decorator replaces the class). Call
  the base explicitly or drop `slots=True` for that class.
