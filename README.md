# MobilityTicketing database

Database work for the MobilityTicketing lectures. Everything for one lecture is in its folder, `lecture01` to `lecture09`. The review guide for Compulsory Assignment 2 is first, and the one for Compulsory Assignment 1 is below it.

## Setup and reset

You need Docker Desktop and a POSIX shell (Git Bash on Windows). Ports 5432 (Postgres), 27017 (MongoDB, lecture 5) and 6379 (Redis, lecture 6) must be free. Lecture 6 also needs a .NET SDK, version 8 or later.

```bash
sh scripts/db-reset.sh        # empty database, then all migrations
sh scripts/db-reset.sh 011    # stop after lecture 2
sh scripts/db-reset.sh 022    # stop after lecture 3
sh scripts/db-reset.sh 000    # no migrations
```

The script recreates the databases. Docker runs the `init/` files listed in `compose.yaml`, and the script then applies every `lectureNN/migrations/` file in number order and loads the lecture 5 MongoDB fixture. Redis starts empty. `docker compose stop` and `start` keep the data. `docker compose down` does not.

In Git Bash, run `export MSYS_NO_PATHCONV=1` before commands that pass a container path like `/scripts/...`. Otherwise Git Bash rewrites it as a Windows path.

Connect with `docker compose exec postgres psql -U mobility -d mobility`. Each lecture README lists the commands that reproduce its results.

**Lectures 7, 8 and 9** are the teacher's standalone starters, each with its own `compose.yaml` and its own PostgreSQL, so they don't use the database above. Run them from their folder. None of them publishes a host port, so they can run next to the root setup.

```bash
export MSYS_NO_PATHCONV=1
(cd lecture07 && docker compose up -d --wait postgres && docker compose build app tests && docker compose run --rm app reset)
(cd lecture08 && docker compose up -d --wait postgres && docker compose exec -T postgres bash /lab/run.sh reset)
(cd lecture09 && docker compose up -d --wait postgres && docker compose exec -T postgres bash /lab/run.sh reset)
```

Their READMEs have the rest. Each lecture is reset by its own `reset` command. Lecture 7 builds a .NET 8 image, so you don't need a local .NET SDK for it.

# Compulsory Assignment 2 review guide

- Group: Solo (Christian Visti Lyth)
- Submitted commit: the commit hash handed in on Moodle
- Setup and reset instructions: [Setup and reset](#setup-and-reset)

## Where to find the work

- **NoSQL, lecture 5: journey-search document model:** [README](lecture05/README.md) · [search](lecture05/mongodb/journey_search.js) · [array bug](lecture05/README.md#3-a-query-that-looks-right-but-isnt) · [changing duplicated data](lecture05/README.md#4-updating-duplicated-data) · [the two models compared](lecture05/README.md#comparing-the-two-models)
- **Key-value, lecture 6: Redis cache:** [README](lecture06/README.md) · [cache-aside](lecture06/CacheLab/CachedJourneySearch.cs) · [cache key](lecture06/CacheLab/CacheKey.cs) · [a cancelled trip in the cache](lecture06/README.md#5-cancel-a-cached-departure) · [Redis stopped](lecture06/README.md#6-stop-redis) · [all output](lecture06/results.txt)
- **Design optimization, lecture 7: route overview:** [README](lecture07/README.md) · [design](lecture07/docs/design.md) · [measurements](lecture07/docs/evidence/lecture07/README.md) · [live query](lecture07/src/MobilityTicketing.Lecture07/Queries/LiveRouteOverviewQuery.cs) · [my tests](lecture07/tests/MobilityTicketing.Lecture07.Tests/StudentTests.cs)
- **Query optimization, lecture 8: departure search:** [README](lecture08/README.md) · [evidence and decision](lecture08/docs/evidence.md) · [query](lecture08/queries/candidate.sql) · [indexes](lecture08/queries/indexes.sql) · [plan files](lecture08/docs/)
- **Transactions, lecture 9: the last seat:** [README](lecture09/README.md) · [evidence](lecture09/docs/evidence.md) · [final function](lecture09/sql/book.sql) · [variants](lecture09/sql/variants/) · [transcript](lecture09/docs/experiments.txt)

## Two decisions worth discussing

### 1. The last seat is decided by one conditional update

**What I chose.** The [booking function](lecture09/sql/book.sql) takes a seat with one statement:

```sql
update lab09.trips set reserved_seats = reserved_seats + 1
where id = ... and status = 'Scheduled' and reserved_seats < capacity
```

The booking row is only inserted if that update changed a row. A unique `request_id`, and a savepoint around the update and insert, make a retried request get its original booking back.

**The alternatives.** Lock first and then read and decide: a row lock, a table lock or an advisory lock. Or an optimistic check that the count is still the one I read.

**Why it fits.** Purchases at rush hour have to be correct and fast, and apps retry requests.
- The update decides on the row as it is at the moment of writing.
- It holds the row lock only until commit.
- It never blocks other trips.
- It protects every code path that books through it.

This was the open limitation in CA1.

**Two passengers, one seat.** First the version that reads, decides and then writes (experiment 1a):

```mermaid
sequenceDiagram
    participant A as Passenger A
    participant T as Trip T-LAST (1 seat)
    participant B as Passenger B
    A->>T: read reserved_seats
    T-->>A: 0, a seat is free
    B->>T: read reserved_seats
    T-->>B: 0, a seat is free
    A->>T: write 0 + 1, insert booking, commit
    B->>T: write its old 0 + 1, insert booking, commit
    Note over A,B: 2 bookings, but the counter says 1
```

Then my function, where the update decides (experiment 2a):

```mermaid
sequenceDiagram
    participant A as Passenger A
    participant T as Trip T-LAST (1 seat)
    participant B as Passenger B
    A->>T: update ... where reserved_seats #lt; capacity
    T-->>A: 1 row. A holds the row lock until commit
    A->>T: insert booking (not committed yet)
    B->>T: update ... where reserved_seats #lt; capacity
    Note over B: waits for A's row lock
    A->>T: commit
    T-->>B: checks the WHERE again, 1 #lt; 1 is false
    T-->>B: 0 rows, LS001 trip full
    Note over A,B: 1 booking, counter 1
```

**Evidence** ([evidence.md](lecture09/docs/evidence.md)):
- **Read, decide, write fails.** It gave 2 bookings and a counter of 1, and BEGIN/COMMIT and the CHECK didn't stop it ([1a](lecture09/docs/evidence.md#1-the-double-booking)).
- **The conditional update works.** The second passenger waits on the first passenger's row lock and then gets `LS001` full. If the first rolls back, the second gets the seat (2a, 2b, 6e).
- **The alternatives fell short** ([3](lecture09/docs/evidence.md#3-explicit-locks), [4](lecture09/docs/evidence.md#4-optimistic-check)):
  - the table lock blocked a booking of a *different* trip (`Lock:relation`),
  - code that skipped the advisory lock double-booked,
  - the optimistic check failed while a seat was still free.
- **The AI review found a real gap.** A concurrent retry of the request that took the last seat got "full" instead of its booking. I reproduced it, fixed it and kept the old version ([7](lecture09/docs/evidence.md#7-ai-review-of-the-final-function)).

### 2. A partial index that matches the departure search

**What I chose.** I rewrote the date filter as a UTC range `[midnight, next midnight)`, and added:

```sql
create index trips_route_scheduled_departure_idx on lab08.trips (route_id, scheduled_departure_utc, id)
    where status = 'Scheduled'
```

**The alternative.** An index on `route_id` alone, which is smaller.

**Why it fits.** Passengers search departures all the time, and the timetable changes rarely. The index has the same columns as the filter and the `ORDER BY`, so PostgreSQL reads the first 20 departures straight from the index and stops, no matter how busy the route is.

**Before.** The baseline search for R-7 on 23 October has to read the whole table:

```mermaid
flowchart LR
    b1["Read all 1,001 table pages<br/>120,008 trips"] --> b2["Convert every departure to a date<br/>and throw away 99.97%"] --> b3["Sort the 38 that are left"] --> b4["Return the first 20<br/>60.7 ms"]
```

**After.** The index is sorted by route, then departure, then id, and only holds Scheduled trips. PostgreSQL jumps to the first R-7 departure on 23 October, reads 20 entries that are already in order, and stops:

```mermaid
flowchart TB
    q["Search: R-7, 23 Oct (UTC),<br/>order by departure, id, limit 20"]
    subgraph idx["trips_route_scheduled_departure_idx"]
        e1["R-6, every day"] --- e2["R-7, earlier days"] --- e3["R-7, 23 Oct, departure 1"] --- e4["R-7, 23 Oct, departures 2 to 19"] --- e5["R-7, 23 Oct, departure 20"] --- e6["R-7, 23 Oct, departures 21 to 38"] --- e7["R-7, later days"]
    end
    q -->|"jump straight here"| e3
    e5 -->|"20 found, stop"| done["Result, already sorted<br/>0.17 ms, 23 buffers"]
    classDef read fill:#E1F5EE,stroke:#0F6E56,color:#085041
    classDef skipped fill:#F1EFE8,stroke:#B4B2A9,color:#5F5E5A
    class e3,e4,e5 read
    class e1,e2,e6,e7 skipped
```

**Evidence** ([evidence.md](lecture08/docs/evidence.md)):
- **Faster on both routes:**
  - R-7 went from 60.7 ms to 0.17 ms (median of 5).
  - R-0, the busy route, went from 39.5 ms to 0.19 ms.
  - Buffers fell from 1007 to 23 and 24.
- **The route-only index wasn't enough.** It still read all 1,001 pages and sorted for R-7, and PostgreSQL didn't use it at all for R-0.
- **The AI second opinion agreed.** It suggested the same index, and without `id` I got an Incremental Sort.
- **The cost:** the index is 4.4 MB against 832 kB, and rescheduling or cancelling a trip now has to update it ([keep or remove](lecture08/docs/evidence.md#keep-or-remove)).

## One limitation or open question

**Nothing keeps the copies in step with Postgres.** Postgres is the source of truth, but the MongoDB search model (lecture 5) and the Redis cache (lecture 6) are copies, and in the labs I update them by hand.
- When a trip is cancelled in Postgres, nothing tells MongoDB.
- Redis only forgets on expiry or a `DEL`. In lecture 6 a passenger was shown a cancelled trip from Redis until I deleted the key ([section 5](lecture06/README.md#5-cancel-a-cached-departure)).
- A booking is still safe, because Postgres decides (lecture 9). But search can show a trip that can't be booked.

How it looks now:

```mermaid
flowchart LR
    P(["Passenger"])
    R[("Redis<br/>search cache, lecture 6")]
    M[("MongoDB<br/>journey_search_by_trip, lecture 5")]
    PG[("Postgres<br/>source of truth")]
    P -->|"1. search, Redis first"| R
    P -->|"2. on a miss"| M
    P ==>|"book, lecture 9"| PG
    PG -.-|"nothing keeps them in step"| M
```

What I would try instead:

```mermaid
flowchart LR
    C["Timetable change,<br/>for example a cancellation"] --> TX["One Postgres transaction:<br/>update trips + insert an outbox row"]
    TX --> W["Worker reads the outbox"]
    W --> M[("MongoDB:<br/>update every copy")]
    W --> R[("Redis:<br/>DEL the matching keys")]
```

**What I would check next.**
1. Write every timetable change to an outbox table in the same Postgres transaction as the change.
2. Let a small worker apply it to MongoDB and delete the matching Redis keys.
3. Cancel a trip and measure how long search keeps showing it, both with the worker running and with it stopped.

# Compulsory Assignment 1 review guide

- Group members: Christian Visti Lyth
- Setup and reset instructions: [Setup and reset](#setup-and-reset)

## Where to find the work

- **Lecture 1: model, workload map and queries:** [README](lecture01/README.md) · [ER diagram](lecture01/README.md#er-diagram) · [schema](lecture01/init/001_relational_baseline.sql) · [queries](lecture01/queries/003_queries.sql.example)
- **Lecture 2: constraints and tests:** [README](lecture02/README.md) · [integrity map](lecture02/integrity-map.md) · [migration](lecture02/migrations/011_ticketing_integrity.sql) · [tests](lecture02/tests/011_ticketing_integrity_test.sql)
- **Lecture 3: reporting experiment and comparison:** [README](lecture03/README.md) · [migrations](lecture03/migrations/) · [comparison](lecture03/experiments/reporting_comparison.sql)
- **Lecture 4: migration stages and verification:** [README](lecture04/README.md) · [migrations](lecture04/migrations/) · [full run](lecture04/experiments/run_lab.sh)

## Two decisions worth discussing

### 1. Composite foreign keys for pairs of columns

**What we chose.** `validations (ticket_id, ticket_code) → tickets (id, ticket_code)` in lecture 2, and `tickets (product_id, product_code) → products (id, code)` during the lecture 4 migration.

**The alternative.** One foreign key per column.

**Why it fits.** A validation must never mix one ticket's id with another ticket's code, and during a migration old and new code write at the same time. With single-column keys each value exists on its own, so a mismatched pair is accepted.

**Evidence.** The [tests](lecture02/README.md#tests) reject a mismatched pair with `23503 validations_ticket_fk`, and the [lecture 4 mismatch test](lecture04/README.md#4-both-versions-side-by-side) is rejected by `tickets_product_pair_fk`.

### 2. Revenue is computed from payments

**What we chose.** `payments` is the only authority, and reports use the function `captured_revenue_for_day`. The materialized view is an optional cache on a refresh schedule.

**The alternative.** The trigger-maintained table `daily_revenue_by_operator`.

**Why it fits.** Reports may lag, but purchases at rush hour must be correct. The trigger only follows inserts, and it writes and locks a summary row inside every payment.

**Evidence.** After a `Failed → Captured` correction, the live query shows 122.00 DKK while the trigger table shows 36.00 ([comparison](lecture03/README.md#where-two-approaches-disagree)). The [side-effect trace](lecture03/README.md#side-effect-trace-of-one-payment-insert) shows the extra writes and locks.

## One limitation or open question

**Nothing stops two purchases from taking the last seat.** `trips_reserved_seats_within_capacity` checks one row at a time, so two transactions that both see one free seat can both write a valid row ([boundary](lecture02/README.md#rules-a-constraint-cannot-solve)). The seat count is not tied to the tickets either ([Issue 1](lecture02/integrity-map.md#issue-1)).

**What we would check next.** Run two sessions that buy the last seat at the same time, then change the purchase to `update trips set reserved_seats = reserved_seats + 1 where id = $1 and reserved_seats < capacity`.
