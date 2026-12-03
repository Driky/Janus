# Python Testing Templates

Copy-pasteable templates for the test types required by each building block.
Tooling: **pytest** as the runner and **Hypothesis** for property tests. In a
Django repo, follow the repo's convention: Django's unittest-style `TestCase`
is fine, and Hypothesis works with it through `hypothesis.extra.django.TestCase`,
which runs each generated example in its own transaction (a plain
`django.test.TestCase` shares one transaction across all examples, so data
leaks between them).

Layout: unit and property tests mirror the source tree
(`tests/domain/booking/test_money.py`, `test_money_properties.py`), integration
tests go under `tests/integration/`, ratchet tests under `tests/architecture/`.
Name test helpers without the `test_` prefix (`a_context()`, not
`test_context()`): pytest collects anything called `test_*`.

## Contents

- [Property test: value object](#property-test-value-object)
- [Property test: aggregate invariants](#property-test-aggregate-invariants)
- [Event bus test](#event-bus-test)
- [Application service: no events on rollback](#application-service-no-events-on-rollback)
- [Ratchet test](#ratchet-test)
- [Common invariants to test](#common-invariants-to-test)

## Property test: value object

```python
import json
import re
from typing import Any

import pytest
from hypothesis import given, settings
from hypothesis import strategies as st

from booking_app.domain.booking.errors import DomainError
from booking_app.domain.booking.money import Money

# Strategies that produce valid domain inputs.
currencies = st.from_regex(r"[A-Z]{3}", fullmatch=True)
moneys = st.builds(Money, st.integers(min_value=0), currencies)


@settings(max_examples=200)
@given(moneys)
def test_money_round_trips_through_json(original: Money) -> None:
    assert Money.from_dict(json.loads(json.dumps(original.to_dict()))) == original


@given(moneys, moneys)
def test_money_equality_is_symmetric_and_consistent_with_hash(a: Money, b: Money) -> None:
    assert (a == b) == (b == a)
    if a == b:
        assert hash(a) == hash(b)


# Expand these strategies to match the domain's actual rejection rules.
invalid_inputs = st.one_of(
    st.tuples(st.integers(max_value=-1), currencies),
    st.tuples(st.floats().filter(lambda f: not f.is_integer()), currencies),
    st.tuples(st.booleans(), currencies),  # bool is an int subclass
    st.tuples(
        st.integers(min_value=0),
        st.text().filter(lambda s: re.fullmatch(r"[A-Z]{3}", s) is None),
    ),
)


@settings(max_examples=200)
@given(invalid_inputs)
def test_money_rejects_invalid_amounts_and_currencies(args: tuple[Any, Any]) -> None:
    with pytest.raises(DomainError):
        Money(*args)
```

The `Any` in the last test is deliberate: it feeds wrongly typed values past
the type checker to prove the runtime validation catches them.

## Property test: aggregate invariants

Generate random command sequences and check the invariant after every step.
Commands the aggregate rejects are fine; the invariant must hold either way.

```python
from contextlib import suppress
from dataclasses import dataclass

from hypothesis import given, settings
from hypothesis import strategies as st

from booking_app.domain.booking.errors import InvariantViolation
from booking_app.domain.booking.ids import BookingId, TripId
from booking_app.domain.booking.money import Money
from booking_app.domain.booking.trip import Trip


@dataclass(frozen=True)
class Reserve:
    booking: int
    seats: int


@dataclass(frozen=True)
class Release:
    booking: int


type Command = Reserve | Release

commands = st.one_of(
    st.builds(Reserve, booking=st.integers(1, 5), seats=st.integers(1, 10)),
    st.builds(Release, booking=st.integers(1, 5)),
)


@settings(max_examples=200)
@given(capacity=st.integers(1, 20), steps=st.lists(commands, max_size=50))
def test_trip_never_reserves_more_seats_than_its_capacity(
    capacity: int, steps: list[Command]
) -> None:
    trip = Trip(TripId("t-1"), capacity, Money(1000, "EUR"))
    for step in steps:
        with suppress(InvariantViolation):
            match step:
                case Reserve(booking=booking, seats=seats):
                    trip.reserve_seats(BookingId(f"b-{booking}"), seats)
                case Release(booking=booking):
                    trip.release_seats(BookingId(f"b-{booking}"))
        assert trip.reserved_seats <= trip.capacity
        assert trip.available_seats >= 0
```

The heavier alternative is `hypothesis.stateful.RuleBasedStateMachine`: each
command becomes a `@rule`, the check becomes an `@invariant`, and Hypothesis
shrinks a failure to the shortest failing sequence of rules. Reach for it when
rules depend on earlier results (for example, only release bookings that were
reserved, via `Bundle`).

```python
from hypothesis.stateful import RuleBasedStateMachine, invariant, rule

booking_ids = st.integers(1, 5).map(lambda n: BookingId(f"b-{n}"))


class TripMachine(RuleBasedStateMachine):
    def __init__(self) -> None:
        super().__init__()
        self.trip = Trip(TripId("t-1"), 10, Money(1000, "EUR"))

    @rule(booking_id=booking_ids, seats=st.integers(1, 10))
    def reserve(self, booking_id: BookingId, seats: int) -> None:
        with suppress(InvariantViolation):
            self.trip.reserve_seats(booking_id, seats)

    @rule(booking_id=booking_ids)
    def release(self, booking_id: BookingId) -> None:
        self.trip.release_seats(booking_id)

    @invariant()
    def within_capacity(self) -> None:
        assert self.trip.reserved_seats <= self.trip.capacity


TestTrip = TripMachine.TestCase
```

## Event bus test

A failing handler must not stop the others, and its failure must be logged
with enough context to find it.

```python
import logging

import pytest

from booking_app.application.event_bus import EventBus
from booking_app.domain.booking.events import BookingConfirmed
from tests.fixtures import a_booking_confirmed_event


def test_bus_runs_every_handler_and_logs_the_one_that_failed(
    caplog: pytest.LogCaptureFixture,
) -> None:
    event = a_booking_confirmed_event()
    bus = EventBus()
    delivered: list[str] = []

    def failing_handler(_: BookingConfirmed) -> None:
        raise RuntimeError("accounting is down")

    def recording_handler(e: BookingConfirmed) -> None:
        delivered.append(e.event_id)

    bus.on(BookingConfirmed, failing_handler)
    bus.on(BookingConfirmed, recording_handler)

    with caplog.at_level(logging.ERROR):
        bus.emit(event)

    assert delivered == [event.event_id]
    [record] = caplog.records
    assert record.getMessage() == "event handler failed"
    assert record.exc_info is not None
    # `extra` fields become LogRecord attributes; __dict__ keeps type checkers quiet.
    assert record.__dict__["event_type"] == "BookingConfirmed"
    assert record.__dict__["event_id"] == event.event_id
    assert record.__dict__["handler"].endswith("failing_handler")
```

For the async bus, make both handlers `async def` and call
`asyncio.run(bus.emit(event))`; the assertions stay the same and no plugin is
needed (use `pytest-asyncio` or `anyio` if the repo already does).

Handler idempotency test: call the handler twice with the same event and assert
the side effect happened once (for example, one invoice for one `event_id`).

## Application service: no events on rollback

Wire real collaborators (in-memory repositories, a real `EventBus`, a unit of
work that can roll back) and make the transaction fail after the aggregate
recorded its event. The in-memory unit of work is a small class rather than a
`@contextmanager`, so its `__exit__` returns `None` and it satisfies
`UnitOfWork`:

```python
# tests/support.py
class _InMemoryScope:
    def __init__(self, uow: InMemoryUnitOfWork) -> None:
        self._uow = uow

    def __enter__(self) -> Transaction:
        return _InMemoryTransaction(id=str(uuid4()))

    def __exit__(
        self,
        exc_type: type[BaseException] | None,
        exc: BaseException | None,
        tb: TracebackType | None,
    ) -> None:
        if exc is None:
            self._uow.commits += 1
        else:
            self._uow.rollbacks += 1  # exception propagates: __exit__ returns None


class InMemoryUnitOfWork:
    def __init__(self) -> None:
        self.commits = 0
        self.rollbacks = 0

    def begin(self) -> _InMemoryScope:
        return _InMemoryScope(self)
```

```python
import pytest

from booking_app.application.confirm_booking import ConfirmBookingInput, confirm_booking
from booking_app.domain.booking.errors import InvariantViolation
from booking_app.domain.booking.events import BookingConfirmed
from tests.support import a_context, build_test_deps, seed_full_trip


def test_confirm_booking_dispatches_no_events_when_the_transaction_rolls_back() -> None:
    deps = build_test_deps()
    dispatched: list[str] = []

    def spy(e: BookingConfirmed) -> None:
        dispatched.append(e.event_id)

    deps.bus.on(BookingConfirmed, spy)
    booking_id = seed_full_trip(deps)  # the trip has no seats left

    with pytest.raises(InvariantViolation, match="seats left"):
        # list() drains the generator: without it nothing runs and the test passes vacuously.
        list(confirm_booking(a_context(), deps, ConfirmBookingInput(booking_id)))

    assert dispatched == []
```

Keep `build_test_deps`, `seed_full_trip` and `a_context` in shared test
support so every application service test can assert on the full event stream
(`list(confirm_booking(...))`).

**Django-pragmatic variant.** `django.test.TestCase` wraps each test in a
transaction that never commits, so `on_commit` callbacks never fire on their
own. `captureOnCommitCallbacks(execute=True)` collects them and runs the ones
that survived; a callback registered inside an `atomic()` block that rolled
back is discarded, so the list stays empty:

```python
class ConfirmBookingTests(TestCase):
    def test_dispatches_no_events_when_the_transaction_rolls_back(self) -> None:
        booking = seed_full_trip()
        dispatched: list[DomainEvent] = []
        bus = EventBus()
        bus.on(BookingConfirmed, dispatched.append)

        with self.captureOnCommitCallbacks(execute=True) as callbacks:
            with self.assertRaisesMessage(InvariantViolation, "seats left"):
                confirm_booking(booking.pk, bus=bus)

        self.assertEqual(callbacks, [])
        self.assertEqual(dispatched, [])
```

## Ratchet test

Enforces the dependency direction between all layers in a codebase that
already breaks it. The test parses every production module with the stdlib
`ast` module, resolves relative imports, maps both ends of each import to a
layer, and checks each edge against the allowed table. It asserts the set of
violations *equals* the pinned list: a new violation fails, and a fixed one
fails until removed, so the list only shrinks. It also catches imports inside
functions and under `TYPE_CHECKING`.

```python
# tests/architecture/test_layers.py
import ast
from pathlib import Path

SRC = Path(__file__).resolve().parents[2] / "src"
ROOT_PACKAGE = "booking_app"

# Module prefix -> layer. Longest match wins.
LAYERS: dict[str, str] = {
    "booking_app.domain": "domain",
    "booking_app.application": "application",
    "booking_app.infrastructure": "infrastructure",
    "booking_app.interface": "interface",
}

# Layers each layer may import besides itself.
ALLOWED: dict[str, frozenset[str]] = {
    "domain": frozenset(),
    "application": frozenset({"domain"}),
    "infrastructure": frozenset({"domain", "application"}),
    "interface": frozenset({"application", "domain"}),
}

# Outside the layers on purpose: the composition root and package markers.
EXEMPT = ("booking_app.bootstrap", "booking_app")

# Third-party packages the domain must not import (persistence, web, jobs).
DOMAIN_FORBIDDEN_EXTERNAL = ("django", "rest_framework", "celery", "sqlalchemy", "requests")

# Pinned ratchet: the exact set of violations allowed today.
# This list can only shrink: fixing a violation means removing it.
# Adding a new entry means you introduced a new boundary violation.
PINNED: frozenset[str] = frozenset({
    # "booking_app.interface.http -> booking_app.infrastructure.db",
})


def _under(module: str, prefix: str) -> bool:
    return module == prefix or module.startswith(f"{prefix}.")


def _layer_of(module: str) -> str | None:
    matches = [prefix for prefix in LAYERS if _under(module, prefix)]
    return LAYERS[max(matches, key=len)] if matches else None


def _module_name(path: Path) -> str:
    parts = path.relative_to(SRC).with_suffix("").parts
    return ".".join(parts[:-1] if parts[-1] == "__init__" else parts)


def _imported(node: ast.AST, module: str, is_package: bool) -> list[str]:
    match node:
        case ast.Import(names=aliases):
            return [alias.name for alias in aliases]
        case ast.ImportFrom(module=target, level=level, names=aliases):
            package = module.split(".") if is_package else module.split(".")[:-1]
            base = package[: len(package) - level + 1] if level else []
            parent = ".".join([*base, *([target] if target else [])])
            # `from pkg import infrastructure` imports a submodule: check both forms.
            return [parent, *(f"{parent}.{alias.name}" for alias in aliases)]
        case _:
            return []


def _violation(from_layer: str, target: str) -> bool:
    if from_layer == "domain" and any(_under(target, p) for p in DOMAIN_FORBIDDEN_EXTERNAL):
        return True
    to_layer = _layer_of(target)
    return to_layer is not None and to_layer != from_layer and to_layer not in ALLOWED[from_layer]


def _scan() -> tuple[set[str], set[str]]:
    unmapped: set[str] = set()
    edges: set[str] = set()
    for path in sorted((SRC / ROOT_PACKAGE).rglob("*.py")):
        module = _module_name(path)
        if module in EXEMPT:
            continue
        from_layer = _layer_of(module)
        if from_layer is None:
            unmapped.add(module)
            continue
        tree = ast.parse(path.read_text(), filename=str(path))
        for node in ast.walk(tree):
            targets = _imported(node, module, path.name == "__init__.py")
            target = next((t for t in targets if _violation(from_layer, t)), None)
            if target is not None:
                edges.add(f"{module} -> {target}")
    return unmapped, edges


def test_dependencies_point_inward() -> None:
    unmapped, violations = _scan()
    assert not unmapped, f"Modules in no layer: {sorted(unmapped)}. Map or exempt them."
    assert sorted(violations) == sorted(PINNED), (
        "Do not add new edges. Fix the import or move the code."
    )
```

**Django-pragmatic app.** Point `SRC` at the project root, set `ROOT_PACKAGE`
to the app, and map its modules instead of folders. `models.py` is domain and
may import `django.db`, so forbid the rest of Django by name:

```python
SRC = Path(__file__).resolve().parents[3]  # project root, from courses/tests/architecture/
ROOT_PACKAGE = "courses"
LAYERS = {
    "courses.models": "domain",
    "courses.values": "domain",
    "courses.events": "domain",
    "courses.services": "application",
    "courses.handlers": "infrastructure",
    "courses.analytics": "infrastructure",
    "courses.outbox": "infrastructure",
    "courses.views": "interface",
    "courses.serializers": "interface",
    "courses.urls": "interface",
    "courses.tasks": "interface",
    "courses.admin": "interface",
}
EXEMPT = ("courses", "courses.apps")
DOMAIN_FORBIDDEN_EXTERNAL = ("django.http", "django.views", "rest_framework", "celery", "requests")
```

and skip `migrations` and `tests` in `_scan` (`if {"migrations", "tests"} &
set(path.parts): continue`). The config-based alternative is **import-linter**:
a `layers` contract (`interface`, `infrastructure`, `application`, `domain`, top
to bottom) plus a `forbidden` contract for the domain's external packages
(`include_external_packages = true`), with known violations as the
`ignore_imports` baseline, run with `lint-imports` in CI. A `layers` contract
only forbids upward imports, so it does not stop interface code from reaching
into infrastructure; keep the test above, or add a second `forbidden` contract
for that edge.

## Common invariants to test

- **Round-trip**: `from_dict(to_dict(x)) == x`, also through `json.dumps`
- **Equality symmetry**: `a == b` implies `b == a`, and `hash(a) == hash(b)`
- **Factory rejection**: construction with invalid random inputs always raises
  `DomainError`
- **Idempotency**: applying an operation twice gives the same result as once
- **Monotonicity**: appending to a collection never shrinks it
- **Conservation**: reserving then releasing seats restores availability
