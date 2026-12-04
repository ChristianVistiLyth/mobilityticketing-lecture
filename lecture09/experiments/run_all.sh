#!/usr/bin/env bash
# Every two-session experiment from the lecture 9 lab, in order. Runs inside the container:
#   docker compose exec -T postgres bash /lab/experiments/run_all.sh > docs/experiments.txt
# Each experiment starts from a fresh fixture. At the end the fixture is reset to sql/book.sql.
set -u
source /lab/experiments/sessions.sh

unsafe_vars() { # session request passenger trip
    printf '\\set trip_id %s\n\\set request_id %s\n\\set passenger_id %s' "$4" "$2" "$3"
}
book() { # request passenger trip
    printf "SELECT lab09.book('%s', '%s', '%s');" "$1" "$2" "$3"
}

# ---------------------------------------------------------------- task 1
experiment "1a. Unsafe read-then-write, READ COMMITTED, T-LAST (capacity 1)"
fresh
open_sessions
step A "$(unsafe_vars A unsafe-A passenger-A T-LAST)
BEGIN ISOLATION LEVEL READ COMMITTED;
\\i /lab/sql/unsafe-read.sql"
step B "$(unsafe_vars B unsafe-B passenger-B T-LAST)
BEGIN ISOLATION LEVEL READ COMMITTED;
\\i /lab/sql/unsafe-read.sql"
step A '\i /lab/sql/unsafe-write.sql
COMMIT;'
step B '\i /lab/sql/unsafe-write.sql
COMMIT;'
close_sessions
inspect

experiment "1b. Same race with reserved_seats = reserved_seats + 1 and no capacity condition"
fresh
open_sessions
step A "$(unsafe_vars A incr-A passenger-A T-LAST)
BEGIN ISOLATION LEVEL READ COMMITTED;
\\i /lab/sql/unsafe-read.sql"
step B "$(unsafe_vars B incr-B passenger-B T-LAST)
BEGIN ISOLATION LEVEL READ COMMITTED;
\\i /lab/sql/unsafe-read.sql"
step A '\i /lab/sql/variants/01-unsafe-write-increment.sql
COMMIT;'
step B '\i /lab/sql/variants/01-unsafe-write-increment.sql
COMMIT;'
close_sessions
inspect

experiment "1c. The same write when each statement commits on its own (no BEGIN in A or B)"
fresh
open_sessions
step A "$(unsafe_vars A auto-A passenger-A T-LAST)
\\i /lab/sql/unsafe-read.sql"
step B "$(unsafe_vars B auto-B passenger-B T-LAST)
\\i /lab/sql/unsafe-read.sql"
step A '\i /lab/sql/variants/01-unsafe-write-increment.sql'
step B '\i /lab/sql/variants/01-unsafe-write-increment.sql'
close_sessions
inspect

# ---------------------------------------------------------------- task 2
experiment "2a. Conditional update, READ COMMITTED, A commits"
fresh 02-conditional.sql
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book request-A passenger-A T-LAST)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book request-B passenger-B T-LAST)"
step A 'COMMIT;'
finish B
step B 'ROLLBACK;'
close_sessions
inspect

experiment "2b. Conditional update, READ COMMITTED, A rolls back"
fresh 02-conditional.sql
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book request-A passenger-A T-LAST)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book request-B passenger-B T-LAST)"
step A 'ROLLBACK;'
finish B
step B 'COMMIT;'
close_sessions
inspect

# ---------------------------------------------------------------- task 3
for variant in 03-row-lock.sql 04-table-lock.sql 05-advisory-lock.sql; do
    experiment "3. $variant: A holds T-LAST, B books T-OTHER, then B tries T-LAST and A commits"
    fresh "$variant"
    open_sessions
    step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book request-A passenger-A T-LAST)"
    step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book other-B passenger-B T-OTHER)"
    if [ -s "$WORK/B.pending" ]; then
        step A 'COMMIT;'
        finish B
        step B 'COMMIT;'
        step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
        step B "$(book request-B passenger-B T-LAST)"
    else
        step B 'COMMIT;'
        step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
        step B "$(book request-B passenger-B T-LAST)"
        step A 'COMMIT;'
        finish B
    fi
    step B 'ROLLBACK;'
    close_sessions
    inspect

    experiment "3. $variant: both book T-LAST, A rolls back"
    fresh "$variant"
    open_sessions
    step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book request-A passenger-A T-LAST)"
    step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book request-B passenger-B T-LAST)"
    step A 'ROLLBACK;'
    finish B
    step B 'COMMIT;'
    close_sessions
    inspect
done

experiment "3. 05-advisory-lock.sql: B takes the unsafe path and ignores the advisory lock"
fresh 05-advisory-lock.sql
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book request-A passenger-A T-LAST)"
step B "$(unsafe_vars B rogue-B passenger-B T-LAST)
BEGIN ISOLATION LEVEL READ COMMITTED;
\\i /lab/sql/unsafe-read.sql"
step B '\i /lab/sql/unsafe-write.sql'
step A 'COMMIT;'
finish B
step B 'COMMIT;'
close_sessions
inspect

experiment "3. Deadlock: A locks T-LAST, B locks T-OTHER, then each asks for the other row"
fresh
open_sessions
step A "BEGIN;
SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
step B "BEGIN;
SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;"
step A "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;"
step B "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
# PostgreSQL stops one of them with 40P01. Its transaction still holds its lock until it rolls back.
finish_any
if [ "$FIRST" = A ]; then OTHER=B; else OTHER=A; fi
step "$FIRST" 'ROLLBACK;'
finish "$OTHER"
step "$OTHER" 'ROLLBACK;'
close_sessions

experiment "3. Same two rows, but both sessions lock T-LAST first, then T-OTHER"
fresh
open_sessions
step A "BEGIN;
SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
step B "BEGIN;"
step B "SELECT id FROM lab09.trips WHERE id = 'T-LAST' FOR UPDATE;"
step A "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;
COMMIT;"
finish B
step B "SELECT id FROM lab09.trips WHERE id = 'T-OTHER' FOR UPDATE;
COMMIT;"
close_sessions

# ---------------------------------------------------------------- task 4
optimistic_read() { # trip
    printf "SELECT reserved_seats AS observed FROM lab09.trips WHERE id = '%s' \\\\gset\n\\\\echo read reserved_seats = :observed" "$1"
}
optimistic_write() { # request passenger trip
    printf "UPDATE lab09.trips SET reserved_seats = reserved_seats + 1
WHERE id = '%s' AND reserved_seats = :observed AND status = 'Scheduled' AND reserved_seats < capacity;
\\\\if :ROW_COUNT
INSERT INTO lab09.bookings (request_id, passenger_id, trip_id) VALUES ('%s', '%s', '%s') RETURNING id;
\\\\else
\\\\echo The count changed since it was read. No booking written, roll back and retry.
\\\\endif" "$3" "$1" "$2" "$3"
}

experiment "4a. Optimistic check on T-TWO (capacity 2): both read, A commits, B retries"
fresh
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-TWO)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-TWO)"
step A "$(optimistic_write opt-A passenger-A T-TWO)
COMMIT;"
step B "$(optimistic_write opt-B passenger-B T-TWO)
ROLLBACK;"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-TWO)
$(optimistic_write opt-B passenger-B T-TWO)
COMMIT;"
close_sessions
inspect

experiment "4b. Optimistic check on T-LAST: both read, A writes first, A commits"
fresh
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-LAST)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-LAST)"
step A "$(optimistic_write opt-A passenger-A T-LAST)"
step B "$(optimistic_write opt-B passenger-B T-LAST)"
step A 'COMMIT;'
finish B
step B "ROLLBACK;
BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-LAST)
ROLLBACK;"
close_sessions
inspect

experiment "4c. Optimistic check on T-LAST: both read, A writes first, A rolls back"
fresh
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-LAST)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;
$(optimistic_read T-LAST)"
step A "$(optimistic_write opt-A passenger-A T-LAST)"
step B "$(optimistic_write opt-B passenger-B T-LAST)"
step A 'ROLLBACK;'
finish B
step B 'COMMIT;'
close_sessions
inspect

# ---------------------------------------------------------------- task 5
for level in "REPEATABLE READ" "SERIALIZABLE"; do
    experiment "5. Unsafe read-then-write at $level, then B retries the whole transaction"
    fresh
    open_sessions
    step A "$(unsafe_vars A iso-A passenger-A T-LAST)
BEGIN ISOLATION LEVEL $level;
\\i /lab/sql/unsafe-read.sql"
    step B "$(unsafe_vars B iso-B passenger-B T-LAST)
BEGIN ISOLATION LEVEL $level;
\\i /lab/sql/unsafe-read.sql"
    step A '\i /lab/sql/unsafe-write.sql
COMMIT;'
    step B '\i /lab/sql/unsafe-write.sql'
    step B "ROLLBACK;
BEGIN ISOLATION LEVEL $level;
\\i /lab/sql/unsafe-read.sql
\\i /lab/sql/unsafe-write.sql
COMMIT;"
    close_sessions
    inspect
done

# ---------------------------------------------------------------- task 6 (final sql/book.sql)
experiment "6a. Final function: replay a committed booking on the now full T-LAST"
fresh
open_sessions
step A "BEGIN;
$(book replay-1 passenger-A T-LAST)
COMMIT;
$(book replay-1 passenger-A T-LAST)"
close_sessions
inspect

experiment "6b. Final function: the same request from A and B at once on T-TWO, A commits"
fresh
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book repeat-A passenger-A T-TWO)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book repeat-A passenger-A T-TWO)"
step A 'COMMIT;'
finish B
step B 'COMMIT;'
close_sessions
inspect

experiment "6c. Final function: the same request from A and B at once on T-TWO, A rolls back"
fresh
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book repeat-A passenger-A T-TWO)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book repeat-A passenger-A T-TWO)"
step A 'ROLLBACK;'
finish B
step B 'COMMIT;'
close_sessions
inspect

experiment "6d. Final function: reuse a booked request ID for another passenger, then another trip"
fresh
open_sessions
step A "$(book reuse-1 passenger-A T-TWO)
$(book reuse-1 passenger-B T-TWO)
$(book reuse-1 passenger-A T-OTHER)"
close_sessions
inspect

experiment "6e. Final function: two different requests for the last seat"
fresh
open_sessions
step A "BEGIN ISOLATION LEVEL READ COMMITTED;
$(book last-A passenger-A T-LAST)"
step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
step B "$(book last-B passenger-B T-LAST)"
step A 'COMMIT;'
finish B
step B 'ROLLBACK;'
close_sessions
inspect

# ---------------------------------------------------------------- task 7 (AI review)
# The schedule the AI review proposed: the same request twice at once, on the LAST seat.
# Run against the function before the review (variant 07) and against the fixed sql/book.sql.
ai_review_schedule() {
    open_sessions
    step A "BEGIN ISOLATION LEVEL READ COMMITTED;"
    step A "$(book repeat-L passenger-A T-LAST)"
    step B "BEGIN ISOLATION LEVEL READ COMMITTED;"
    step B "$(book repeat-L passenger-A T-LAST)"
    step A 'COMMIT;'
    finish B
    step B 'ROLLBACK;'
    step B "$(book repeat-L passenger-A T-LAST)"
    close_sessions
    inspect
}

experiment "7a. AI review schedule against the function before the review (variant 07)"
fresh 07-final-before-ai-review.sql
ai_review_schedule

experiment "7b. AI review schedule against the fixed sql/book.sql"
fresh
ai_review_schedule

echo
echo "################ Back to a fresh fixture with sql/book.sql"
fresh
