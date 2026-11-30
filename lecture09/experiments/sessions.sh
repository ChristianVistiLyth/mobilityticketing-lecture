#!/usr/bin/env bash
# Two psql sessions, A and B, that get their SQL one step at a time, like two terminal windows.
# Runs inside the postgres container. Prints one transcript in the order things happen:
#   A> the SQL sent to session A
#   A| what session A printed
#   B| ... waiting (Lock:transactionid)   when B's statement is blocked by a lock
# psql runs with ON_ERROR_STOP off, so after an error the session keeps going, like a terminal.

WORK=/tmp/lab09-sessions
DB=(-X -U mobility -d mobility_l09)
STEP=0

psql_quiet() { psql "${DB[@]}" -q -v ON_ERROR_STOP=1 "$@"; }

open_sessions() {
    rm -rf "$WORK"
    mkdir -p "$WORK"
    for s in A B; do
        mkfifo "$WORK/$s.in"
        PGAPPNAME="session-$s" psql "${DB[@]}" -v ON_ERROR_STOP=0 -v VERBOSITY=verbose -P pager=off \
            < "$WORK/$s.in" > "$WORK/$s.out" 2>&1 &
        echo $! > "$WORK/$s.pid"
        echo 0 > "$WORK/$s.seen"
        : > "$WORK/$s.pending"
    done
    exec 3> "$WORK/A.in" 4> "$WORK/B.in"
}

close_sessions() {
    printf '\\q\n' >&3
    printf '\\q\n' >&4
    exec 3>&- 4>&-
    wait "$(cat "$WORK/A.pid")" "$(cat "$WORK/B.pid")" 2> /dev/null || true
}

# Prints the session's new output up to the marker line and remembers how far it got.
print_until() {
    local s=$1 marker=$2 seen end
    seen=$(cat "$WORK/$s.seen")
    end=$(grep -n -F -x "$marker" "$WORK/$s.out" | cut -d: -f1)
    sed -n "$((seen + 1)),$((end - 1))p" "$WORK/$s.out" | grep -v '^LOCATION:' | sed "s/^/$s| /"
    echo "$end" > "$WORK/$s.seen"
}

lock_wait() {
    psql "${DB[@]}" -At -c "select wait_event_type || ':' || wait_event from pg_stat_activity
        where application_name = 'session-$1' and state = 'active' and wait_event_type = 'Lock'"
}

# step A|B SQL: sends the SQL and waits until it has finished or is blocked by a lock.
step() {
    local s=$1 sql=$2 fd marker waited=0 waiting
    [ "$s" = A ] && fd=3 || fd=4
    STEP=$((STEP + 1))
    marker="@@done-$STEP@@"
    printf '%s\n' "$sql" | sed "s/^/$s> /"
    printf '%s\n\\echo %s\n' "$sql" "$marker" >&"$fd"
    while :; do
        if grep -q -F -x "$marker" "$WORK/$s.out"; then
            print_until "$s" "$marker"
            return
        fi
        waiting=$(lock_wait "$s")
        if [ -n "$waiting" ]; then
            echo "$s| ... waiting ($waiting)"
            echo "$marker" > "$WORK/$s.pending"
            return
        fi
        sleep 0.05
        waited=$((waited + 1))
        if [ "$waited" -gt 400 ]; then echo "$s| ... no answer after 20 s"; return; fi
    done
}

# finish A|B: waits for a statement that was blocked and prints what it returned.
finish() {
    local s=$1 marker waited=0
    marker=$(cat "$WORK/$s.pending")
    while ! grep -q -F -x "$marker" "$WORK/$s.out"; do
        sleep 0.05
        waited=$((waited + 1))
        if [ "$waited" -gt 400 ]; then echo "$s| ... still waiting after 20 s"; return; fi
    done
    echo "$s| ... continues"
    print_until "$s" "$marker"
    : > "$WORK/$s.pending"
}

# finish_any: both sessions are blocked (a deadlock). Waits for the one PostgreSQL stops first,
# prints it and sets FIRST to A or B.
finish_any() {
    local waited=0 s marker
    FIRST=""
    while [ -z "$FIRST" ]; do
        for s in A B; do
            marker=$(cat "$WORK/$s.pending")
            if [ -n "$marker" ] && grep -q -F -x "$marker" "$WORK/$s.out"; then
                FIRST=$s
                break
            fi
        done
        [ -n "$FIRST" ] && break
        sleep 0.05
        waited=$((waited + 1))
        if [ "$waited" -gt 400 ]; then echo "... nobody continued after 20 s"; return; fi
    done
    finish "$FIRST"
}

# Fresh fixture, then optionally a function variant instead of sql/book.sql.
fresh() {
    PGOPTIONS='-c client_min_messages=warning' psql_quiet -f /lab/database/setup.sql > /dev/null
    if [ -n "${1:-}" ]; then
        psql_quiet -f "/lab/sql/variants/$1" > /dev/null
        echo "(fresh fixture, lab09.book = sql/variants/$1)"
    else
        echo "(fresh fixture, lab09.book = sql/book.sql)"
    fi
}

inspect() {
    echo "-- result"
    psql "${DB[@]}" -P pager=off -f /lab/sql/inspect.sql
}

experiment() {
    echo
    echo "################ $1"
}
