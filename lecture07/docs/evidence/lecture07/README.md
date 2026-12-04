# Results

All output is from one run of [run_demo.sh](../../../run_demo.sh): [demo-output.txt](demo-output.txt). The test results in [test-output.txt](test-output.txt) are from the test run, not from `run_demo.sh`. The SQL of every measured read is in [sql/](sql/), because `logs/` is not committed.

## Reads

| Data size | Read | Executed commands | Route entities | Trip entities | SQL log |
| --- | --- | ---: | ---: | ---: | --- |
| 4 routes / 9 trips | Baseline | 5 | 4 | 9 | [baseline-4-routes.sql](sql/baseline-4-routes.sql) |
| 4 routes / 9 trips | Live board | 1 | 0 | 0 | [live-4-routes.sql](sql/live-4-routes.sql) |
| 200 routes / 100,000 trips | Baseline | 201 | 200 | 100,000 | [baseline-200-routes.sql](sql/baseline-200-routes.sql) |
| 200 routes / 100,000 trips | Live board | 1 | 0 | 0 | [live-200-routes.sql](sql/live-200-routes.sql) |
| 4 routes / 9 trips | Published plan | 1 | 0 | 0 | [snapshot-morning.sql](sql/snapshot-morning.sql) |

The two reads on the large fixture:

```mermaid
flowchart TB
    subgraph live["Live board: projection"]
        direction TB
        l1["1 SQL statement"] --> l2["Count and earliest departure per route,<br/>from the trips_route_window index"] --> l3["200 rows into RouteOverviewDto<br/>0 entities, 41 ms"]
    end
    subgraph base["Baseline: lazy loading"]
        direction TB
        b1["1 query: all 200 routes"] --> b2["1 query per route for its trips<br/>200 queries"] --> b3["100,000 Trip entities in memory"] --> b4["Filter and count in the application"]
    end
```

**The baseline is an N+1.** It reads the routes, and lazy loading then runs one query per route for its trips. It loads every trip of every route into memory, also the ones outside the window, and filters in C#. With 200 routes that is 201 queries and 100,000 Trip objects.

**The live board is one statement.** It projects straight into `RouteOverviewDto`, so EF never creates entities. The count and the earliest departure are two correlated subqueries per route, and PostgreSQL answers both from the `trips_route_window` index:

```sql
SELECT r.id, r.short_name,
  (SELECT count(*)::int FROM lab07.trips AS t
   WHERE r.id = t.route_id AND t.status = 'Scheduled'
     AND t.scheduled_departure_utc >= @__from_0 AND t.scheduled_departure_utc < @__to_1),
  (SELECT min(t0.scheduled_departure_utc) FROM lab07.trips AS t0
   WHERE r.id = t0.route_id AND t0.status = 'Scheduled'
     AND t0.scheduled_departure_utc >= @__from_0 AND t0.scheduled_departure_utc < @__to_1)
FROM lab07.routes AS r
ORDER BY r.id
```

On the large fixture the plan is an `Index Only Scan using trips_route_window` per route, and the whole query runs in 41 ms (`EXPLAIN ANALYZE` in [demo-output.txt](demo-output.txt)). The plan still shows 50,017 heap fetches, so PostgreSQL also checked table pages, most likely because the table wasn't vacuumed yet after the large load.

I also considered eager loading with `Include`, but I didn't build or measure it. My reasoning:
- `Include(r => r.Trips)` is one query too, but it loads every trip of every route as entities (100,000 on the large fixture) and counts in C#.
- A filtered `Include` that only takes Scheduled trips in the window would still create about 46,000 Trip entities. The plan shows 231 per route on average, times 200 routes. It would also send all their columns back.

Projection sends 200 rows with four values each.

## The check sequence

| Step | Result |
| --- | --- |
| `publish morning` | `Published` |
| `book T201 campus-1`, twice | `Booked`, then `AlreadyBooked` with the same receipt (`2026-11-30T09:26:10.783616Z`) |
| `cancel T102` | `Cancelled` |
| `rename R1 "City Ring"` | `Renamed` |
| `book T102 cancelled-1` | `Cancelled`, exit code 2 |
| `overview` | R1 is now City Ring / 1 / 06:20 |
| `snapshot morning` | still City Loop / 2 / 06:00 |
| `publish revised`, `snapshot revised` | City Ring / 1 / 06:20 |
| `publish morning` again | `AlreadyPublished` |
| `publish morning` for 07:00-08:00 | `Snapshot 'morning' belongs to another time window.`, exit code 1 |

The booking of T102 was rejected because the trip is cancelled now, even though the old morning plan still shows it. An old screen doesn't authorize a booking.

## Tests

[test-output.txt](test-output.txt) lists every test by name: the 9 Starter, 38 Acceptance and 5 of my own all pass.

My tests are in [StudentTests.cs](../../../tests/MobilityTicketing.Lecture07.Tests/StudentTests.cs):

| Test | What it protects |
| --- | --- |
| `A_revised_plan_records_the_changes_and_the_morning_plan_keeps_the_old_values` | The lab's check sequence. A new plan gets the new values, and the old plan is still City Loop / 2 / 06:00 |
| `Two_different_plans_published_at_the_same_time_keep_their_own_window_and_rows` | Concurrency. Two plans with different IDs and windows at the same time must not mix up windows or rows |
| `A_failed_publication_can_be_retried_with_the_same_ID` | Failure. A crash before commit must not leave a half plan or block the ID, and the retry stores the values that are current then |
| `Parallel_cancellations_of_one_trip_report_one_cancellation` | Concurrency. Eight cancellations of the same trip give one `Cancelled` and seven `AlreadyCancelled`, and the trip row stays |
| `Rename_trims_the_name_and_rejects_a_name_of_only_spaces` | Input. The name is trimmed, and a name that is only spaces is rejected without changing anything |
