# MobilityTicketing database

Database work for the MobilityTicketing lectures. Everything for one lecture is in its folder, `lecture01` to `lecture09`.

| Assignment | Lectures | Weeks | Review guide |
| --- | --- | --- | --- |
| Compulsory Assignment 2 | `lecture05` to `lecture09` | 40 to 45 | [Below in this README](#compulsory-assignment-2-review-guide) |
| Compulsory Assignment 1 | `lecture01` to `lecture04` | 35 to 38 | [CA1-review-guide.md](CA1-review-guide.md) |

| Lecture | Week | Topic | Assignment | Runs on |
| --- | --- | --- | --- | --- |
| [lecture01](lecture01/README.md) | 35 | Relational model, workload map and queries | CA1 | Root Postgres |
| [lecture02](lecture02/README.md) | 36 | Constraints and tests | CA1 | Root Postgres |
| [lecture03](lecture03/README.md) | 37 | Where reporting logic runs | CA1 | Root Postgres |
| [lecture04](lecture04/README.md) | 38 | Changing product identity | CA1 | Root Postgres |
| [lecture05](lecture05/README.md) | 40 | MongoDB journey search | CA2 | Root MongoDB |
| [lecture06](lecture06/README.md) | 41 | Redis cache | CA2 | Root MongoDB and Redis |
| [lecture07](lecture07/README.md) | 43 | Route overview with EF Core | CA2 | Its own Postgres |
| [lecture08](lecture08/README.md) | 44 | Query optimization | CA2 | Its own Postgres |
| [lecture09](lecture09/README.md) | 45 | Transactions: the last seat | CA2 | Its own Postgres |

Week 39 was the CA1 hand-in. Week 42 was the autumn holiday. Weeks 46 and 47 are not part of CA2, so they aren't in this repo.

## Setup and reset

Requirements:  
1. You need Docker Desktop and Git Bash on Windows.  
2. These ports must be free: 5432 (Postgres), 27017 (MongoDB) and 6379 (Redis).  
3. .NET SDK, version 8 or later. Lecture 6 targets .NET 8 and also runs on a newer .NET.


Script for reset:
```bash
sh scripts/db-reset.sh        # empty database, then all migrations
sh scripts/db-reset.sh 011    # stop after lecture 2
sh scripts/db-reset.sh 022    # stop after lecture 3
sh scripts/db-reset.sh 000    # no migrations
```

The script recreates the databases. Docker runs the `init/` files listed in `compose.yaml`, and the script then applies every `lectureNN/migrations/` file in number order and loads the lecture 5 MongoDB fixture. Redis starts empty. `docker compose stop` and `start` keep the Postgres and MongoDB data, but not Redis, which runs without persistence. `docker compose down` removes the Postgres data. MongoDB keeps its data in the `mobility-mongo` volume until `down -v`, which the reset script runs.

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

- **NoSQL, lecture 5 (week 40): journey-search document model:** [README](lecture05/README.md) · [search](lecture05/mongodb/journey_search.js) · [test searches](lecture05/README.md#2-the-search) · [array bug](lecture05/README.md#3-a-query-that-looks-right-but-isnt) · [changing duplicated data](lecture05/README.md#4-updating-duplicated-data) · [the two models compared](lecture05/README.md#comparing-the-two-models)
- **Key-value, lecture 6 (week 41): Redis cache:** [README](lecture06/README.md) · [cache-aside](lecture06/CacheLab/CachedJourneySearch.cs) · [cache key](lecture06/CacheLab/CacheKey.cs) · [tests A-D](lecture06/README.md#4-tests-a-d) · [a cancelled trip in the cache](lecture06/README.md#5-cancel-a-cached-departure) · [Redis stopped](lecture06/README.md#6-stop-redis) · [all output](lecture06/results.txt)
- **Design optimization, lecture 7 (week 43): route overview:** [README](lecture07/README.md) · [design](lecture07/docs/design.md) · [measurements](lecture07/docs/evidence/lecture07/README.md) · [live query](lecture07/src/MobilityTicketing.Lecture07/Queries/LiveRouteOverviewQuery.cs) · [my tests](lecture07/tests/MobilityTicketing.Lecture07.Tests/StudentTests.cs)
- **Query optimization, lecture 8 (week 44): departure search:** [README](lecture08/README.md) · [evidence and decision](lecture08/docs/evidence.md) · [query](lecture08/queries/candidate.sql) · [indexes](lecture08/queries/indexes.sql) · [result check](lecture08/run.sh) · [plan files](lecture08/docs/)
- **Transactions, lecture 9 (week 45): the last seat:** [README](lecture09/README.md) · [evidence](lecture09/docs/evidence.md) · [final function](lecture09/sql/book.sql) · [single-session check](lecture09/sql/check.sql) and [its output](lecture09/docs/check.txt) · [variants](lecture09/sql/variants/) · [transcript](lecture09/docs/experiments.txt)

## Two decisions worth discussing

### 1. The last seat is decided by one conditional update

**What I chose.** The [booking function](lecture09/sql/book.sql) takes a seat with one statement:

```sql
update lab09.trips set reserved_seats = reserved_seats + 1
where id = ... and status = 'Scheduled' and reserved_seats < capacity
```

The booking row is only inserted if that update changed a row. A unique `request_id`, and a savepoint around the update and insert, make a retried request get its original booking back.

**The invariant.** For every trip, `reserved_seats` equals the number of bookings and is never above `capacity`. The seat and the booking are written in the same transaction, and the update only adds a seat while one is free.

**The alternatives.** Lock first and then read and decide: a row lock, a table lock or an advisory lock. Or an optimistic check that the count is still the one I read.

**Why it fits.** Purchases at rush hour have to be correct and fast, and apps retry requests.
- The update decides on the row as it is at the moment of writing.
- It holds the row lock only until commit.
- It never blocks other trips.
- It protects every code path that books through it.

This was the [open limitation in CA1](CA1-review-guide.md#one-limitation-or-open-question).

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

Then the conditional update that my final function uses, where the update decides (experiment 2a):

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

**Before and after.** The lab measures two routes on 23 October. R-7 is a quiet route with 38 scheduled departures that day. R-0 is the busy route, with 991 that day and about 75% of all trips. Both sides start with the same search: the first 20 R-7 departures on 23 October. Yellow is what PostgreSQL reads, and grey is what it skips:

```mermaid
flowchart TB
    subgraph after["After: the sorted index"]
        direction TB
        aq["Find the first 20<br/>R-7 departures<br/>on 23 Oct"]
        a1["Other routes<br/>and earlier days<br/>in the index<br/>skipped"]
        a2["R-7 on 23 Oct,<br/>departures 1 to 20,<br/>already in order<br/>read"]
        a3["Departures 21 to 38,<br/>later days and<br/>other routes<br/>skipped"]
        a4["Nothing to sort,<br/>return 20<br/>0.17 ms,<br/>23 buffers"]
        aq ~~~ a1 ~~~ a2 ~~~ a3 ~~~ a4
        aq -->|"jump straight here"| a2
        a2 -->|"stop after 20"| a4
    end
    subgraph before["Before: the whole table"]
        direction TB
        bq["Find the first 20<br/>R-7 departures<br/>on 23 Oct"]
        b1["Start at the top:<br/>trips of every<br/>route and day<br/>read"]
        b2["The 38 R-7 trips<br/>on 23 Oct, mixed<br/>in with the others<br/>read"]
        b3["More trips,<br/>to the end<br/>of the table<br/>read"]
        b4["Throw away 99.97%,<br/>sort 38, return 20<br/>60.7 ms,<br/>1,007 buffers"]
        bq --> b1 --> b2 --> b3 --> b4
    end
    classDef read fill:#FAEEDA,stroke:#854F0B,color:#633806
    classDef skipped fill:#F1EFE8,stroke:#B4B2A9,color:#5F5E5A
    class b1,b2,b3,a2 read
    class a1,a3 skipped
```

A buffer is one 8 kB page that PostgreSQL read. For R-0 the After side looks the same, only with more grey around it: 0.19 ms and 24 buffers.

**Evidence** ([evidence.md](lecture08/docs/evidence.md)):
- **Faster on both routes:**
  - R-7 went from 60.7 ms to 0.17 ms (median of 5).
  - R-0, the busy route, went from 39.5 ms to 0.19 ms.
  - Buffers fell from 1,007 to 23 and 24.
- **The route-only index wasn't enough.** It still read all 1,001 pages and sorted for R-7, and PostgreSQL didn't use it at all for R-0.
- **The AI second opinion agreed.** It suggested the same index, and without `id` I got an Incremental Sort.
- **The cost:** the index is 4408 kB against 832 kB, and rescheduling or cancelling a trip now has to update it ([keep or remove](lecture08/docs/evidence.md#keep-or-remove)).

## One limitation or open question

**Nothing keeps the copies in step with Postgres.** Postgres is the source of truth, but the MongoDB search model (lecture 5) and the Redis cache (lecture 6) are copies, and in the labs I update them by hand.
- When a trip is cancelled in Postgres, nothing tells MongoDB.
- Redis only forgets on expiry or a `DEL`. In lecture 6 a passenger was shown a cancelled trip from Redis until I deleted the key ([section 5](lecture06/README.md#5-cancel-a-cached-departure)).
- A booking is still safe, because Postgres decides (lecture 9). But search can show a trip that can't be booked.

**How it looks now.** One cancelled trip, step by step. Redis caches what MongoDB returns, and MongoDB is a copy of Postgres:

```mermaid
sequenceDiagram
    participant PG as Postgres
    participant M as MongoDB
    participant R as Redis
    participant A as Passenger's app
    Note over PG: Trip T is cancelled
    Note over M,R: Nothing tells them.<br/>Both still show trip T
    A->>R: search
    R-->>A: hit, trip T
    A->>PG: book trip T
    PG-->>A: rejected, LS002 cancelled
```

**What I would try instead: an outbox.** The cancellation and an outbox row are written in the same Postgres transaction. If it commits, both are saved. If it fails, neither is. A small worker reads the outbox, updates MongoDB and deletes the matching Redis keys. The same cancelled trip:

```mermaid
sequenceDiagram
    participant PG as Postgres
    participant W as Worker
    participant M as MongoDB
    participant R as Redis
    participant A as Passenger's app
    Note over PG: One transaction,<br/>cancel trip T and<br/>insert an outbox row
    Note over PG,W: Until the worker runs,<br/>search still shows trip T
    W->>PG: read new outbox rows
    PG-->>W: trip T cancelled
    W->>M: update every copy of trip T
    W->>R: DEL the matching keys
    A->>R: search
    R-->>A: miss
    A->>M: search
    M-->>A: no trip T
    A->>R: SET the new result
```

**What is still open.**
- **The copies are still behind for a moment.** Until the worker has run, search shows the cancelled trip. That delay is what I would measure: cancel a trip and time how long search keeps showing it, with the worker running and with it stopped.
- **An old result can come back.** A search that read MongoDB just before the update can write the old result to Redis just after the `DEL` ([section 5](lecture06/README.md#5-cancel-a-cached-departure)). The outbox doesn't fix that. A short expiry limits how long it lasts. The lab used 20 seconds, and in lecture 6 I proposed 60 seconds for search results outside the lab.
