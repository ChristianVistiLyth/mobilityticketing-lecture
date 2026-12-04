# Who gets the last seat?

Every experiment below is in [experiments.txt](experiments.txt), from one run of [experiments/run_all.sh](../experiments/run_all.sh).

I couldn't type into two terminals at once, so the script plays both of them. It starts two `psql` sessions, A and B, inside the container and sends them one step at a time, in the order from the lab. If a step blocks on a lock, the script reads `pg_stat_activity` and writes `... waiting (Lock:<type>)`. Then it carries on with the other session. `A>` is what A was sent and `A|` is what A printed.

Each experiment starts from a fresh fixture. The supplied single-session checks pass: [check.txt](check.txt).

## Experiments

"Seats" is `reserved_seats` on the trip. "Bookings" is the number of booking rows for that trip.

| # | Isolation | Order of statements | Who waits, on what | Errors (SQLSTATE) | Final bookings / seats |
| --- | --- | --- | --- | --- | --- |
| 1a | READ COMMITTED | A reads, B reads, A writes the stale value + 1 and commits, B does the same | Nobody | None | T-LAST: **2 bookings / 1 seat** |
| 1b | READ COMMITTED | As 1a, but the write is `reserved_seats + 1` with no capacity condition | Nobody | B: `23514` check `trips_check`, then `25P02`, so B's COMMIT became ROLLBACK | T-LAST: 1 / 1 |
| 1c | autocommit | As 1b, but no BEGIN, so each statement commits on its own | Nobody | B: `23514` on the UPDATE. The INSERT still ran and committed | T-LAST: **2 bookings / 1 seat** |
| 2a | READ COMMITTED | Conditional update. A books T-LAST and keeps the transaction open, B books T-LAST, A commits | B, on `Lock:transactionid` (A's row) | B: `LS001` trip full | T-LAST: 1 / 1 (A) |
| 2b | READ COMMITTED | As 2a, but A rolls back | B, on `Lock:transactionid` | None | T-LAST: 1 / 1 (B) |
| 3 row | READ COMMITTED | Row lock (`FOR UPDATE`). A holds T-LAST, B books T-OTHER, then T-LAST, A commits | T-OTHER: nobody. T-LAST: B on `Lock:transactionid` | B: `LS001` on T-LAST | T-LAST 1 / 1, T-OTHER 1 / 1 |
| 3 row | READ COMMITTED | Row lock, both book T-LAST, A rolls back | B, on `Lock:transactionid` | None | T-LAST: 1 / 1 (B) |
| 3 table | READ COMMITTED | Table lock. A holds T-LAST, B books **T-OTHER** | B, on `Lock:relation`, until A commits | Then B: `LS001` on T-LAST | T-LAST 1 / 1, T-OTHER 1 / 1 |
| 3 table | READ COMMITTED | Table lock, both book T-LAST, A rolls back | B, on `Lock:relation` | None | T-LAST: 1 / 1 (B) |
| 3 advisory | READ COMMITTED | Advisory lock (9009, trip key). A holds T-LAST, B books T-OTHER, then T-LAST, A commits | T-OTHER: nobody. T-LAST: B on `Lock:advisory` | B: `LS001` on T-LAST | T-LAST 1 / 1, T-OTHER 1 / 1 |
| 3 advisory | READ COMMITTED | Advisory lock, both book T-LAST, A rolls back | B, on `Lock:advisory` | None | T-LAST: 1 / 1 (B) |
| 3 advisory, rogue | READ COMMITTED | A books T-LAST with the advisory lock. B runs the unsafe read and write, without the advisory lock | B's UPDATE, on `Lock:transactionid` (A's row lock, not the advisory lock) | None | T-LAST: **2 bookings / 1 seat** |
| 3 deadlock | READ COMMITTED | A locks T-LAST, B locks T-OTHER, A asks for T-OTHER, B asks for T-LAST | A, then B, both on `Lock:transactionid` | A: `40P01` deadlock detected. B went on after A rolled back | No changes |
| 3 same order | READ COMMITTED | Both lock T-LAST first, then T-OTHER | B, on `Lock:transactionid`, until A commits | None | No changes |
| 4a | READ COMMITTED | Optimistic on T-TWO (capacity 2). Both read 0, A updates where count = 0 and commits, B updates where count = 0, then retries | Nobody | None. B: `UPDATE 0`, rolled back, retried: read 1, `UPDATE 1` | T-TWO: 2 / 2 |
| 4b | READ COMMITTED | Optimistic on T-LAST. Both read 0, A updates (open), B updates, A commits | B, on `Lock:transactionid` | None. B: `UPDATE 0`, the retry read 1 = full | T-LAST: 1 / 1 (A) |
| 4c | READ COMMITTED | As 4b, but A rolls back | B, on `Lock:transactionid` | None. B: `UPDATE 1` | T-LAST: 1 / 1 (B) |
| 5 RR | REPEATABLE READ | Unsafe read and write. Both read 0, A writes and commits, B writes | Nobody | B: `40001` could not serialize access due to concurrent update. Retry: read 1, no seat, no booking | T-LAST: 1 / 1 (A) |
| 5 SER | SERIALIZABLE | Same as 5 RR | Nobody | B: `40001`, same message. Retry: no seat | T-LAST: 1 / 1 (A) |
| 6a | READ COMMITTED | Final function: book and commit, then replay the same request on the now full trip (the replay in autocommit) | Nobody | None. Both calls return id 1 | T-LAST: 1 / 1 |
| 6b | READ COMMITTED | Final function: the same request in A and B, A commits | B, on `Lock:transactionid` | None. B returns **id 1**, A's booking | T-TWO: 1 / 1 |
| 6c | READ COMMITTED | As 6b, but A rolls back | B, on `Lock:transactionid` | None. B returns id 2 | T-TWO: 1 / 1 (B) |
| 6d | autocommit | Final function: book `reuse-1`, then reuse it for another passenger and for another trip | Nobody | `LS004` twice | T-TWO: 1 / 1, T-OTHER: 0 / 0 |
| 6e | READ COMMITTED | Final function: two different requests for T-LAST, A commits | B, on `Lock:transactionid` | B: `LS001` trip full | T-LAST: 1 / 1 (A) |
| 7a | READ COMMITTED | AI review case, function **before** the fix (variant 07): the same request in A and B on T-LAST, A commits | B, on `Lock:transactionid` | B: **`LS001` trip full**, although its booking exists. A later replay returns 1 | T-LAST: 1 / 1 |
| 7b | READ COMMITTED | Same schedule, fixed `sql/book.sql` | B, on `Lock:transactionid` | None. B returns **id 1** | T-LAST: 1 / 1 |

My own SQLSTATEs from the functions:

| Code | Meaning |
| --- | --- |
| `LS001` | full |
| `LS002` | cancelled |
| `LS003` | missing trip |
| `LS004` | request ID already used for another passenger or trip |
| `LS005` | optimistic check failed (variant 6). Experiments 4a-4c ran the same check as plain SQL in the two sessions, so this code doesn't appear in the transcript |
| `22023` | blank input |

## 1. The double booking

**1a.** Both sessions read `reserved_seats = 0` and decided there was a seat. A wrote `0 + 1` and committed. Then B wrote its own stale `0 + 1`, the value from its read before A committed. So two committed bookings sit next to a counter of 1.

- **BEGIN and COMMIT didn't prevent it.** A transaction makes B's two writes all-or-nothing, but it doesn't stop A from changing the row between B's read and B's write. At READ COMMITTED each statement sees the newest committed data, and nothing checks the old decision again when B writes.
- **The CHECK accepted it.** `reserved_seats = 1` is a valid value for a trip with capacity 1. The CHECK only sees the row it is checking, not how many bookings exist.

**1b.** With `reserved_seats = reserved_seats + 1` the database adds to the current committed value. B's update tried to write 2 and failed with `23514` (`trips_check`). Its insert then failed with `25P02`, and the whole transaction rolled back. The CHECK protects the counter's range, so it can never go above capacity. It doesn't prove that the number of booking rows matches the counter, because nothing links the two tables.

**1c.** Without BEGIN, each statement commits on its own. B's update failed, but its insert still committed: 2 bookings again with a counter of 1. The booking and the counter have to change in the same transaction.

## 2. Conditional update

`UPDATE ... SET reserved_seats = reserved_seats + 1 WHERE id = ... AND status = 'Scheduled' AND reserved_seats < capacity` is the statement that makes the capacity decision.

- In 2a, B's update waited for A's row lock. When A committed, PostgreSQL checked B's WHERE again on the new row version (1 < 1 is false), so it matched zero rows and B got `LS001`. In 2b, A rolled back, the row was still 0 and B got the seat.
- Reading availability first is not enough, because the read can be out of date by the time you write (1a). The update decides on the row as it is when the write happens.
- It does not avoid waiting. B waited for A every time. It only avoids the wrong result.
- Zero rows tells you the trip wasn't bookable. It can't tell missing, cancelled and full apart. My function reads the trip again only to choose the error message.

## 3. Explicit locks

- **Row lock (`SELECT ... FOR UPDATE`):** only bookings of the same trip wait. B's booking of T-OTHER went straight through. The lock is held from `FOR UPDATE` until commit or rollback, so the longer the transaction (a slow app, or a payment call inside it), the longer every other passenger on that trip waits.
- **Table lock (`LOCK TABLE ... IN EXCLUSIVE MODE`):** B's booking of T-OTHER waited for A's booking of T-LAST (`Lock:relation`), although the passengers wanted different trips. All bookings on all trips go one at a time.
- **Advisory lock (`pg_advisory_xact_lock(9009, key)`):** behaves like the row lock when everyone uses it. T-OTHER didn't wait, and T-LAST waited on `Lock:advisory`. In the rogue experiment, B skipped the advisory lock and ran the unsafe read and write. B only waited at its UPDATE, on A's row lock (`Lock:transactionid`) from A's own update. After A committed, B wrote its stale `0 + 1`: 2 bookings and 1 seat. An advisory lock only protects code that follows the convention. The database doesn't connect it to the trips table, and the row locks that updates take are a separate thing.
- **Deadlock:** A held T-LAST and wanted T-OTHER, B held T-OTHER and wanted T-LAST. After about a second PostgreSQL stopped A with `40P01 deadlock detected`. A's transaction still held T-LAST until A rolled back, and then B got it. With the same lock order in both sessions (T-LAST first), B just waited and there was no deadlock.
- **What to retry after a deadlock:** the whole transaction, from the start, after a rollback. The fix is to always lock rows in the same order, for example sorted by trip ID.

## 4. Optimistic check

The update only goes through if `reserved_seats` still equals the value that was read.

- **4a (T-TWO).** B's update matched zero rows, but there was still a seat. A had only taken the first of two. B rolled back, read again (1) and booked. A failed optimistic check means "something changed", not "full".
- **4b (T-LAST).** B's update waited for A's row lock, so an optimistic check doesn't mean the database takes no locks. After A committed, it matched zero rows, and the retry read 1, which is full.
- **4c.** A rolled back, so the count was still 0 and B booked.
- **Compared with the conditional update:** both wait for the other writer. The conditional update decides on the current value and never needs a retry when a seat is free. The optimistic version retried in 4a even though there was a free seat.
- **Comparing the count can miss a change.** If the count goes 0 to 1 and back to 0 (a booking and then a cancellation) between my read and my write, the check passes although the row changed. A `version` column that goes up on every change (`WHERE version = :seen_version`) would catch that.

## 5. Isolation levels

- **At REPEATABLE READ,** B's write of the row A had changed failed with `40001` (could not serialize access due to concurrent update). B rolled back and retried the whole transaction: the new read saw 1, no seat, and nothing was written.
- **Retrying only the failed UPDATE would not work.** Its value and the decision to book came from B's old read. B has to read again in a new transaction.
- **At SERIALIZABLE** the test looks the same: the same `40001` and the same retry. Both levels stop two transactions from updating the same row from the same old snapshot.
  - The difference is what SERIALIZABLE also catches. If two transactions read the same rows but write different rows, REPEATABLE READ lets both commit. That is a *write skew*, which the PostgreSQL documentation describes as a serialization anomaly still possible at Repeatable Read.
  - For example, a rule like "a passenger may hold at most one booking across T-TWO and T-OTHER". Two transactions both check it, then each insert on a different trip.
  - So protecting this one shared counter doesn't prove that rules spanning several rows are safe.
- **How the app handles `40001` (and `40P01`):**
  - Roll back and run the whole transaction again, reads included.
  - At most three attempts, with a short random wait between them.
  - If it still fails, the passenger sees "We couldn't complete your booking, please try again" and nothing is booked.
- **No external payment inside the retry loop.** A retry would run the payment again and could charge the passenger twice. The payment should be outside the database transaction, made idempotent with the request ID, so a repeat can't take the money twice.

## 6. Repeated requests (final `sql/book.sql`)

The final function is the conditional update plus request-ID handling. `lab09.existing_booking` looks up the request ID: it returns the booking when passenger and trip match, NULL when there is none, and `LS004` otherwise.

1. It looks up the request ID first. A match is returned at once.
2. Then the conditional update. If that matches zero rows, it looks up the request ID again before it says full, cancelled or missing. That second lookup came from the AI review (section 7).
3. Then the insert.
4. Steps 2 and 3 are inside a `BEGIN ... EXCEPTION WHEN unique_violation` block, which works as a savepoint. If the insert hits the unique `request_id` because a concurrent call with the same ID committed first, the seat this call took is undone together with the insert, and the function returns the other call's booking.

Results:

- **6a:** a replay on the full T-LAST returned the original id 1.
- **6b:**
  - B's call started before A committed, so its first lookup found nothing.
  - B then waited for A's row lock. After A committed, B's update went through (1 < 2), and its insert hit the unique `request_id`.
  - The exception block undid B's seat, and B returned A's id 1. The result is one booking and one seat.
- **6c:** A rolled back, so B's call made the booking, as id 2. A's id 1 was never real: an id returned inside a transaction is only confirmed after commit.
- **6d:** both reuses got `LS004`, and the original booking and counters didn't change.
- **The supplied checks pass.**

Why the request ID alone isn't enough:

- **A unique request ID doesn't stop two different requests from taking the last seat.** They have different IDs, so the unique constraint has nothing to say. In 6e, the conditional update is what stopped B (`LS001`).
- **Checking for an existing ID before inserting isn't enough without the constraint.** In 6b, B's check ran while A's booking was uncommitted and found nothing. Only the UNIQUE constraint stopped the second insert.

## 7. AI review of the final function

I used **Claude Opus 5.5 (`claude-opus-5-5`)**, run as a separate Claude Code sub-agent that only got the prompt below. It couldn't run anything.

**My prompt** (the full schema, function and trace were pasted in, shortened here):

> Answer only from the information in this message. Do not use any tools, do not read files and do not run commands.
>
> Review this PostgreSQL 17 booking function for concurrency and repeated-request errors.
>
> Schema: [the trips and bookings tables from database/setup.sql, and the fixture]
>
> Function (it runs in the caller's transaction and never commits): [sql/book.sql as it was then, now kept as sql/variants/07-final-before-ai-review.sql]
>
> Here is one two-session experiment, including statement order and actual output: [experiment 6b: the same request from A and B on T-TWO, B waits, A commits, B returns 1, one booking, one seat]
>
> Find one case this test does not cover. Give an exact A/B schedule (statement by statement, with isolation levels) and predict the final bookings, the reserved_seats counter and any SQLSTATE each session gets. State the assumption your suggestion tests.

**What it said, in short:**
- **The case:** the same concurrent retry as 6b, but on **T-LAST**.
- **Why it fails:**
  1. B's first lookup runs before A commits, so it finds nothing.
  2. B then waits for A's row lock.
  3. After A commits, B's update checks `1 < 1` again and matches zero rows.
  4. So B raises `LS001` "full" and never reaches the insert, where the `unique_violation` handler would have caught it.
- **Its prediction:** A gets id 1, B gets `LS001`, one booking, 1 seat, and a later replay returns 1.
- **The assumption it tests:** a repeated request always gets its original booking back, whatever the timing.
- **Suggested fixes (not tested by the AI):** look the request ID up again before raising `LS001`/`LS002`/`LS003`, or serialize same-ID calls with an advisory lock on the request ID.

**My prediction before running it:** the same as the AI's. Following my own code, B's update has to wait for A and then sees the seat as taken, and the handler only catches `unique_violation`. 6b only passed because T-TWO still had a free seat.

**What actually happened (7a, the function before the fix):** exactly that. B got `LS001: Trip T-LAST is full` although its booking existed, and the same call in a new transaction returned 1. The same request gave two different answers depending on timing. A client would have told the passenger the booking failed while the booking was there.

**What I changed:** I accepted the first suggested fix.
- When the update matches zero rows, the function looks the request ID up again before deciding why.
- Under READ COMMITTED that new statement sees A's committed booking, so B returns it.
- I kept the old version as [variant 07](../sql/variants/07-final-before-ai-review.sql).
- I didn't take the advisory lock, because the lookup is enough and doesn't add a second lock convention.
- After the change, 7b returns id 1 to B, every other experiment gives the same result as before, and the supplied checks still pass.

**Conclusion:**
- **What the AI found:** the AI found a real case my tests didn't cover.
- **What the experiment established:** the run, not the AI, showed it was real and that the fix works.
- **Still untested:** the same race at REPEATABLE READ or SERIALIZABLE. There I expect B's update to fail with `40001`, and a retry of the whole transaction then gets the replay. I also haven't tested a request that is replayed while the trip is being cancelled.

## What I chose and why

The final function uses the **conditional update**, plus the **unique request ID** for retries.

- The capacity decision is one statement.
- The row lock lasts only from that update to commit.
- Other trips are never blocked, unlike the table lock.
- The check is inside the write itself, so there is no separate lock to remember first, unlike the advisory lock. It still only protects bookings that go through it: a writer that ignores the `WHERE` condition could still create too many bookings, as the rogue experiment in section 3 shows.
- It doesn't fail when a seat is still free, unlike the optimistic check.

The variants I decided against are kept in [sql/variants/](../sql/variants/).
