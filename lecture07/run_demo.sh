#!/bin/sh
# The lecture 7 check sequence and the baseline/live comparison at both data sizes.
# Copies the SQL log of each measured read to docs/evidence/lecture07/sql/, because the
# logs/ folder is ignored by git.
#
#   cd lecture07 && sh run_demo.sh
set -u
cd "$(dirname "$0")"

app() { docker compose --progress quiet run --rm app "$@"; }
step() { echo; echo "######## $1"; }
# A measured read: prints the rows (or only the counts with --counts) and keeps its SQL log as NAME.sql.
measured() {
    name=$1; shift
    counts_only=no
    if [ "$1" = "--counts" ]; then counts_only=yes; shift; fi
    out=$(app "$@")
    if [ $counts_only = yes ]; then
        printf '%s\n' "$out" | grep -E '"Strategy"|"ExecutedReadCommands"|"MaterializedRoutes"|"MaterializedTrips"'
    else
        printf '%s\n' "$out" | sed '/"Commands"/,$d'
    fi
    log=$(printf '%s\n' "$out" | sed -n 's/^SQL: docs\/evidence\/lecture07\/logs\/\(.*\)$/\1/p')
    mkdir -p docs/evidence/lecture07/sql
    cp "docs/evidence/lecture07/logs/$log" "docs/evidence/lecture07/sql/$name.sql"
    echo "(SQL: docs/evidence/lecture07/sql/$name.sql)"
}

docker compose up -d --wait postgres > /dev/null 2>&1
docker compose build app tests > /dev/null 2>&1 || { echo "build failed"; exit 1; }

step "Small fixture: lazy baseline and live board"
app reset
measured baseline-4-routes baseline
measured live-4-routes overview

step "Check sequence"
app publish morning
app book T201 campus-1
app book T201 campus-1
app cancel T102
app rename R1 "City Ring"
app book T102 cancelled-1
echo "exit code: $?"
measured live-after-changes overview
measured snapshot-morning snapshot morning
app publish revised
measured snapshot-revised snapshot revised

step "Retry and conflict for a plan ID"
app publish morning
app publish morning 2026-10-23T07:00:00Z 2026-10-23T08:00:00Z
echo "exit code: $?"

step "Large fixture: 200 routes and 100,000 trips"
app reset
app scale
measured baseline-200-routes --counts baseline
measured live-200-routes --counts overview

step "Plan of the live query on the large fixture"
docker compose exec -T postgres psql -U mobility -d mobility_l07 -c "explain (analyze, costs off)
SELECT r.id, r.short_name,
  (SELECT count(*)::int FROM lab07.trips AS t
   WHERE r.id = t.route_id AND t.status = 'Scheduled'
     AND t.scheduled_departure_utc >= '2026-10-23T06:00:00Z' AND t.scheduled_departure_utc < '2026-10-23T07:00:00Z'),
  (SELECT min(t0.scheduled_departure_utc) FROM lab07.trips AS t0
   WHERE r.id = t0.route_id AND t0.status = 'Scheduled'
     AND t0.scheduled_departure_utc >= '2026-10-23T06:00:00Z' AND t0.scheduled_departure_utc < '2026-10-23T07:00:00Z')
FROM lab07.routes AS r ORDER BY r.id"

step "Back to the small fixture"
app reset
