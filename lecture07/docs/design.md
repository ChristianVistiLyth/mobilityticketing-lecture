# Design decision

## Sketch

```text
QUERIES (read only, CreateContext so the counters are attached)
  live board       LiveRouteOverviewQuery  -> routes + trips      (1 SQL statement, no entities)
  published plan   PublishedPlanQuery      -> published_plans
                                              + published_plan_rows (1 SQL statement, no entities)

COMMANDS (DatabaseSession.WriteAsync = one transaction each)
  cancel   CancelTripCommand    lock "trip:<id>"      -> lock trips row -> status = Cancelled
  rename   RenameRouteCommand   lock "route:<id>"     -> routes.short_name = trimmed name
  book     BookTripCommand      lock "booking:<req>"  -> existing booking? return it
                                                      -> lock trips row -> Scheduled? insert bookings row
  publish  PublishPlanCommand   lock "publish:<id>"   -> plan exists? same window: return it, other window: conflict
                                                      -> run the live query inside the transaction
                                                      -> insert published_plans + one published_plan_rows per route
                                                      -> BeforePublishCommit hook -> commit
```

## Two designs for the live board

**A: Compute it on every read.** One query counts the Scheduled trips per route in the window and takes the earliest departure. Nothing extra is stored.

**B: Keep a current-summary table**, with one row per route and the count and next departure, updated by every cancellation and trip change.

I chose A. The board can be asked for any window up to 24 hours, down to the microsecond, so B would need a summary per possible window, or it would only work for one fixed window. A cancellation in B has to update the summary in the same transaction as the trip, or the two drift apart, like the trigger table in lecture 3. In A, a cancellation only changes `trips.status`, and the next read shows it. The cost is that A reads trips on every request, but the existing index `trips_route_window` on (route, departure), with status included, covers it: 41 ms for 200 routes and 100,000 trips, in one statement.

A published plan is different, because it has to keep the values it showed. So publishing copies the rows into `published_plans` and `published_plan_rows`. Those rows don't reference routes or trips, so a rename or cancellation can't change them. A new plan ID captures the new values.

The check sequence shows it. `morning` was published before I cancelled T102 and renamed R1:

```mermaid
flowchart LR
    CH["cancel T102<br/>rename R1"] --> LIVE[("routes + trips")]
    LIVE -->|"read every time"| BOARD["Live board<br/>R1: City Ring, 1 trip, 06:20"]
    LIVE -->|"copied once, when morning was published"| PLAN[("published_plans<br/>+ published_plan_rows")]
    PLAN --> SNAP["Plan morning<br/>R1: City Loop, 2 trips, 06:00"]
```

## Transaction boundaries, rules and retries

- **Booking** is one transaction.
  - The advisory lock on the request ID makes retries of the same request wait for each other.
  - The first thing it checks is whether the request already has a booking. Then a retry gets the original receipt, even after the trip was cancelled. The same request ID for another trip is `RequestConflict`.
  - Then it locks the trip row (`FOR UPDATE`), checks that the trip is Scheduled and inserts the booking.
  - Cancellation locks the same row, so the two can't both win.
  - `request_id` is the primary key of `bookings`, so the database also stops a duplicate.
- **Publication** is one transaction.
  - The advisory lock on the plan ID makes retries wait.
  - The same ID with the same window returns `AlreadyPublished` and writes nothing. The same ID with another window throws `SnapshotConflictException`.
  - The live query runs inside the same transaction, then the header and rows are inserted and the hook runs before commit. If anything fails, nothing is saved.
- **Times** of receipts and publications are cut to whole microseconds before they are saved, because PostgreSQL stores microseconds. The value we return is then the same as the value read back on a retry. A window with a finer time than a microsecond is rejected instead (`TimeWindow.Validate`).
