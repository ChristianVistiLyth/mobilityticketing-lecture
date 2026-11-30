#!/bin/sh
# Runs the lecture 6 experiments in the order of lecture06/README.md and prints what happens.
# Needs Docker Desktop and the .NET SDK. Stops and starts the redis and mongo services on the way,
# and leaves both running with a fresh lecture 5 fixture.
#
#   sh lecture06/run_experiments.sh
set -u
cd "$(dirname "$0")/.."
export MSYS_NO_PATHCONV=1

redis() { docker compose exec -T redis redis-cli "$@"; }
mongo_eval() { docker compose exec -T mongo mongosh mobility --quiet --eval "$1"; }
reset_mongo() {
    docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/reset.js > /dev/null
    docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/build_by_trip.js > /dev/null
}
app() { dotnet lecture06/CacheLab/bin/Release/net8.0/CacheLab.dll "$@"; }
step() { echo; echo "######## $1"; }
wait_until_expired() {
    while [ "$(redis TTL "$1")" != "-2" ]; do sleep 0.5; done
}

step "Start mongo and redis, fresh lecture 5 fixture, build the cache program"
docker compose up -d --wait mongo redis > /dev/null 2>&1
redis PING
reset_mongo
dotnet build lecture06/CacheLab -c Release -v quiet -nologo > /dev/null || { echo "build failed"; exit 1; }
echo "ready"

step "1. A stop name with a 20 second expiry"
redis SET stop:LAB06:STOP-NORREPORT "Norreport" EX 20
redis GET stop:LAB06:STOP-NORREPORT
redis TTL stop:LAB06:STOP-NORREPORT
echo "(waiting for the value to expire)"
wait_until_expired stop:LAB06:STOP-NORREPORT
echo "GET after expiry: '$(redis GET stop:LAB06:STOP-NORREPORT)'"
redis TTL stop:LAB06:STOP-NORREPORT

step "1. Last week's search without a cache"
app uncached morning

step "2. The incomplete key"
app incomplete-key

step "2. The complete key"
app keys

MORNING_KEY=$(app key morning)
EVENING_KEY=$(app key evening)

step "4. Test A: repeat a search"
redis DEL "$MORNING_KEY"
app morning
app morning

step "4. Test B: cache an empty result"
redis DEL "$EVENING_KEY"
app evening
app evening

step "4. Test C: expire a result"
redis EXPIRE "$MORNING_KEY" 1
wait_until_expired "$MORNING_KEY"
echo "TTL is now $(redis TTL "$MORNING_KEY")"
app morning
echo "TTL after the search: $(redis TTL "$MORNING_KEY")"

step "4. Test D: invalid values"
redis SET "$MORNING_KEY" 'not-json' EX 20
app morning
redis SET "$MORNING_KEY" '{"schemaVersion":1,"cachedAtUtc":"2026-10-09T08:00:00Z","items":[]}' EX 20
app morning
redis SET "$MORNING_KEY" '{"schemaVersion":2,"cachedAtUtc":"2026-10-09T08:00:00Z"}' EX 20
app morning
echo "value after the last search starts with: $(redis GET "$MORNING_KEY" | cut -c1-60)"

step "5. Cancel a cached departure (expiry 5 minutes)"
reset_mongo
redis DEL "$MORNING_KEY"
app morning --ttl 300
echo "-- cancel every copy of LAB05-T-OK in MongoDB"
mongo_eval 'printjson(db.journey_search_by_trip.updateMany({ _id: /^LAB05:/, tripId: "LAB05-T-OK" }, { $set: { status: "Cancelled" } }))'
app uncached morning
echo "-- cached search before the key expires"
app morning --ttl 300
echo "-- delete the exact key"
redis DEL "$MORNING_KEY"
app morning --ttl 300
reset_mongo
redis DEL "$MORNING_KEY"

step "6. Test A: Redis is unavailable"
docker compose stop redis 2>&1 | tail -1
app morning
echo "-- the same with the client's default backlog policy (queue and wait for a reconnect)"
LAB06_DEFAULT_BACKLOG=1 app morning

step "6. Test B: Redis and MongoDB are unavailable"
docker compose stop mongo 2>&1 | tail -1
app morning
echo "exit code: $?"

step "6. Restore the services"
docker compose start mongo redis 2>&1 | tail -1
docker compose up -d --wait mongo redis > /dev/null 2>&1
app morning

step "7. Ten concurrent searches, 200 ms delay before the MongoDB query"
app concurrent --delay 200
echo "-- same thing without the delay"
app concurrent

step "8. Two seat counts"
redis SET availability:LAB06:TRIP-ONE 0 EX 60
redis SET availability:LAB06:TRIP-TWO 10 EX 60
redis GET availability:LAB06:TRIP-ONE
redis GET availability:LAB06:TRIP-TWO
redis DEL availability:LAB06:TRIP-TWO
echo "GET after delete: '$(redis GET availability:LAB06:TRIP-TWO)'"

step "8. Decrease only a positive count"
redis SET availability:LAB06:TRIP-ONE 1 EX 60
redis --eval /scripts/lecture06/decrement_if_positive.lua availability:LAB06:TRIP-ONE
redis --eval /scripts/lecture06/decrement_if_positive.lua availability:LAB06:TRIP-ONE
echo "stored value: $(redis GET availability:LAB06:TRIP-ONE)"
redis DEL availability:LAB06:TRIP-ONE
redis --eval /scripts/lecture06/decrement_if_positive.lua availability:LAB06:TRIP-ONE

step "9. Route and stop values"
redis SET route:LAB06:CPH:LINE-M2 '{"routeId":"LINE-M2","shortName":"M2","mode":"metro"}' EX 86400
redis GET route:LAB06:CPH:LINE-M2
redis DEL route:LAB06:CPH:LINE-M2
redis SET stop:LAB06:CPH:STOP-NORREPORT '{"stopId":"STOP-NORREPORT","name":"Norreport"}' EX 86400
redis GET stop:LAB06:CPH:STOP-NORREPORT
redis DEL stop:LAB06:CPH:STOP-NORREPORT

echo
echo "done"
