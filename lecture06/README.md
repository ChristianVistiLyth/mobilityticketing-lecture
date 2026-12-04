# Lecture 6: Redis cache for journey search

I put Redis in front of the journey search from lecture 5. The search reads from `journey_search_by_trip`, the model I picked in lecture 5. Redis only holds disposable copies, with no persistence. MongoDB is the source for search, and Postgres is still the source of truth behind it.

| What | File |
| --- | --- |
| The lecture 5 search, adapted to `journey_search_by_trip` | [CacheLab/MongoJourneySearch.cs](CacheLab/MongoJourneySearch.cs) |
| Cache key | [CacheLab/CacheKey.cs](CacheLab/CacheKey.cs) |
| Cache-aside with failure handling | [CacheLab/CachedJourneySearch.cs](CacheLab/CachedJourneySearch.cs) |
| Commands for the experiments | [CacheLab/Program.cs](CacheLab/Program.cs) |
| Seat counter | [redis/decrement_if_positive.lua](redis/decrement_if_positive.lua) |
| Runs every experiment in order | [run_experiments.sh](run_experiments.sh) |
| Output of one full run | [results.txt](results.txt) |

The first commit in [pull request #4](https://github.com/ChristianVistiLyth/mobilityticketing-lecture/pull/4) is the teacher's starter: `CacheLab.csproj`, the original `MongoJourneySearch.cs` and the original `Program.cs`. The rest is mine. The package versions are in the project file (`MongoDB.Driver` 3.12.0, `StackExchange.Redis` 3.3.1, .NET 8).

## Reproduce

You need Docker Desktop and a .NET SDK, version 8 or later. The program targets .NET 8, and it runs on a newer .NET if 8 isn't installed.

```bash
sh lecture06/run_experiments.sh
```

It takes about two minutes, mostly because section 1 waits 20 seconds for a key to expire. It stops and starts Redis and MongoDB on the way, and ends with both running and a fresh fixture. One search on its own:

```bash
docker compose up -d --wait mongo redis
dotnet run --project lecture06/CacheLab -- morning
```

The other commands are `evening`, `search FROM TO START END` (times with `Z` or an offset, for example `2026-10-02T06:00:00Z`), `uncached morning`, `key morning`, `incomplete-key`, `keys` and `concurrent`, plus `--ttl seconds` and `--delay ms`.

## 1. Redis and last week's search

`SET ... EX 20` stored the stop name, and `TTL` showed 18 seconds left. After it expired, `GET` returned nothing and `TTL` returned `-2`. The uncached search still returns only `LAB05-T-OK`.

## 2. The cache key

First the deliberately incomplete key:

```text
incomplete key: search:LAB06:CPH:STOP-NORREPORT:STOP-AIRPORT
morning 06-07, stored under it: ["LAB05-T-OK"]
evening 18-19, uncached search: []
evening 18-19, read from the same key: ["LAB05-T-OK"]
```

The evening search got the morning result because the key doesn't contain the time window. Both searches map to the same key, so whatever was stored first is served to both. A key has to contain every input that changes the result.

[CacheKey.cs](CacheLab/CacheKey.cs) builds the key from `search`, `LAB06`, the format version `v2`, the city, both stops and both times:

- **Ids:** each id goes through `Uri.EscapeDataString`, so a `:` inside an id can't be mistaken for a separator. They keep their case.
- **Times:** they are converted to UTC and written in the same format, so the same instant always gives the same key.
- **Bad input:** an empty id or an end that is not after the start is rejected before Redis is touched.

```text
morning key: search:LAB06:v2:CPH:STOP-NORREPORT:STOP-AIRPORT:2026-10-02T06:00:00.0000000Z:2026-10-02T07:00:00.0000000Z
A:B / C key: search:LAB06:v2:CPH:A%3AB:C:2026-10-02T06:00:00.0000000Z:2026-10-02T07:00:00.0000000Z
A / B:C key: search:LAB06:v2:CPH:A:B%3AC:2026-10-02T06:00:00.0000000Z:2026-10-02T07:00:00.0000000Z
PASS  morning and evening give different keys
PASS  origin and destination reversed give different keys
PASS  06:00Z and 08:00+02:00 give the same key
PASS  stop pairs A:B / C and A / B:C give different keys
PASS  ids keep their case
PASS  an empty id is rejected
PASS  an end that is not after the start is rejected
```

## 3. Cache-aside

[CachedJourneySearch.cs](CacheLab/CachedJourneySearch.cs) works like this:

1. Build the key. That also validates the request.
2. Read the key from Redis.
   - **A valid value:** print `hit` and return it, without calling MongoDB.
   - **No value:** print `miss`.
   - **A value that isn't readable JSON, has the wrong `schemaVersion`, has no timestamp or no `items`:** print `invalid` and treat it as a miss.
3. On a miss, call MongoDB and count the call. An empty result is cached too.
4. Save `{ schemaVersion: 2, cachedAtUtc, items }` with one `SET` that carries the expiry (20 seconds by default). Value and expiry are never written separately. A read never renews the expiry, so a popular key still expires.

The three paths, with the times from section 4 and section 6:

```mermaid
sequenceDiagram
    participant S as Search
    participant R as Redis
    participant M as MongoDB
    S->>R: GET the search key
    alt hit with a valid value
        R-->>S: items, 0 MongoDB calls (54 ms)
    else miss, or a value I can't use
        R-->>S: nothing, or invalid
        S->>M: search journey_search_by_trip
        M-->>S: items (181 ms)
        S->>R: SET key value EX 20
    else Redis is down
        R--xS: fails at once (FailFast)
        S->>M: search journey_search_by_trip
        M-->>S: items (124 ms)
        Note over S,R: no SET, because Redis just failed
    end
```

Failures:

| Situation | What it does |
| --- | --- |
| Redis read fails | Prints `cache unavailable` and asks MongoDB. It skips the write, because Redis just failed |
| Redis write fails after MongoDB answered | Returns the MongoDB result anyway |
| MongoDB fails and there is no usable cached value | Prints `search error` and exits with code 1. It never returns `[]` |

## 4. Tests A-D

| Test | Key | Source | Trips | MongoDB calls | Search time |
| --- | --- | --- | --- | --- | --- |
| A, first search | morning | MongoDB (miss) | `LAB05-T-OK` | 1 | 181 ms |
| A, again within 20 s | morning | Redis (hit) | `LAB05-T-OK` | 0 | 54 ms |
| B, first search | evening | MongoDB (miss) | `[]` | 1 | 175 ms |
| B, again | evening | Redis (hit) | `[]` | 0 | 46 ms |
| C, after `EXPIRE key 1` and `TTL -2` | morning | MongoDB (miss) | `LAB05-T-OK` | 1 | 172 ms |
| D, `not-json` | morning | MongoDB (invalid) | `LAB05-T-OK` | 1 | 120 ms |
| D, `schemaVersion: 1` | morning | MongoDB (invalid) | `LAB05-T-OK` | 1 | 115 ms |
| D, JSON without `items` | morning | MongoDB (invalid) | `LAB05-T-OK` | 1 | 120 ms |

After test C the key had a new expiry (`TTL 19` or `20`, depending on how long the program took to start). After test D the bad value was replaced by a valid one (`{"schemaVersion":2,...`). The times are for the search only. Starting the program and connecting adds about 230-1100 ms. All outputs are in [results.txt](results.txt).

## 5. Cancel a cached departure

With a 5 minute expiry:

| Step | Result |
| --- | --- |
| Cached search, fills the key | `LAB05-T-OK` from MongoDB |
| Cancel every copy of `LAB05-T-OK` in MongoDB | `modifiedCount: 2` |
| Uncached search | `[]` |
| Cached search before the key expires | `LAB05-T-OK` from Redis (hit) |
| `DEL` the exact key, then the cached search | `[]` from MongoDB (miss) |

```mermaid
sequenceDiagram
    participant S as Passenger's search
    participant R as Redis
    participant M as MongoDB
    S->>R: GET key
    R-->>S: miss
    S->>M: search
    M-->>S: LAB05-T-OK
    S->>R: SET key, 5 minute expiry
    Note over M: I cancel every copy of LAB05-T-OK
    S->>R: the same search
    R-->>S: hit, LAB05-T-OK, a cancelled trip
    Note over R: I DEL the exact key
    S->>R: the same search
    R-->>S: miss
    S->>M: search
    M-->>S: nothing
```

- **What the passenger saw.** Before I deleted the key, the passenger was shown a trip that was already cancelled, and could go to the platform for nothing. After the delete the search went to MongoDB and returned `[]`. Deleting a cached value that should no longer be used is cache invalidation.
- **If MongoDB hadn't got the cancellation yet.** Deleting the Redis key would not help. The next miss would read the old data from MongoDB and put it back in Redis for another full expiry (20 seconds by default, 5 minutes in this test). Invalidation only works in the right order: first the source is updated (Postgres, then the MongoDB copy), then the Redis key is deleted.
- **An in-progress search can write the old result back.** A search can read MongoDB just before the cancellation lands and write to Redis just after my `DEL`. Then the stale result is cached again, and nothing deletes it until it expires. The delete didn't fail, it just happened between that search's read and its write. I haven't fixed this. A short expiry limits how long it can last.

## 6. Stop Redis

| Situation | Result | Search time |
| --- | --- | --- |
| Redis stopped | `cache unavailable`, `LAB05-T-OK` from MongoDB | 124 ms |
| Redis stopped, client's default backlog policy | the same result | 5918 ms |
| Redis and MongoDB stopped | `search error: TimeoutException ...`, exit code 1 | 2150 ms |
| Both started again | `LAB05-T-OK` from MongoDB (miss) | 242 ms |

The first time I ran it, a search with Redis stopped took about 6 seconds, even with every Redis timeout at 500 ms. StackExchange.Redis keeps commands in a backlog while it is disconnected and waits to see if it reconnects. A configured timeout doesn't tell you how long the whole search waits. I set `BacklogPolicy.FailFast`, so a command fails at once when there is no connection and the search goes straight to MongoDB. `LAB06_DEFAULT_BACKLOG=1` switches back to the default to measure it.

With both stopped, the search fails visibly after MongoDB's 2 second server selection timeout. It does not return an empty list, which would look like "no departures". `MongoDB calls: 1` counts the attempt.

## 7. Ten searches at once

```text
batch 1: 10 miss, MongoDB calls 10
batch 2: 10 hit, MongoDB calls 0
```

All ten requests in the first batch read Redis at about the same time. None of them finds a value, because the first one hasn't written it yet, so all ten ask MongoDB and all ten write the same result. With the 200 ms delay the window is wide, but I got 10 calls without the delay too, because a MongoDB call takes longer than it takes to start ten requests. The second batch is all hits. I didn't do the optional fix for this.

## 8. Seat counter

```text
GET availability:LAB06:TRIP-ONE   -> 0
GET availability:LAB06:TRIP-TWO   -> 10
GET after DEL of TRIP-TWO         -> (nothing)
decrement_if_positive with 1 seat -> 0, then -1, stored value 0
decrement_if_positive, key gone   -> availability unknown
```

- **One key per route and date can't work.** It holds one number. If it says 0, the trip with 10 free seats is hidden. If it says 10, the full trip is sold. Seats belong to a trip.
- **Missing is not zero.** `0` means we know the trip is full. A missing key means we don't know, because it expired or was never loaded, and we have to ask Postgres. If a missing key counted as 0, free trips would look sold out.
- **The Lua script is atomic.** Redis runs it as one step, so no other request can change the counter between the check and `DECR`. It returned 0, then -1 because the trip was full, and the value stayed 0.
- **This is not a purchase.** The script did not reserve a seat in Postgres, create a ticket or take a payment. It only changed a number in a cache that has no persistence and can expire. A real purchase still has to do the Postgres transaction. The Redis counter can be used to show roughly how many seats are left, but Postgres decides who gets the last seat.

## 9. What belongs in Redis

`SET`, `GET` and `DEL` on one route value and one stop value work (see [results.txt](results.txt)).

The proposed expiry times:

- **Search results, 30 minutes:** no. A cancellation would be hidden for up to half an hour, as section 5 shows.
- **Route/day seat counts, 8 hours:** no. Seats are per trip (section 8), and they change with every purchase.
- **Route information, 24 hours:** fine. It rarely changes.
- **Stop information, 24 hours:** fine. It rarely changes.

| Data | Example key | Example value | Source | Expiry | Who updates it | When it is deleted | If Redis has no usable copy |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Search results | `search:LAB06:v2:CPH:STOP-NORREPORT:STOP-AIRPORT:<start>:<end>` | `{schemaVersion:2, cachedAtUtc, items:[...]}` | MongoDB `journey_search_by_trip` | 60 s | The search, on a miss | When it expires. Deleted on a cancellation if we know the key | MongoDB |
| Trip availability | `availability:LAB06:TRIP-ONE` | `10` | Postgres `trips` (capacity minus reserved seats) | 30 s | The purchase, after its Postgres transaction commits | On expiry, and when the trip is cancelled | Postgres |
| Route information | `route:LAB06:CPH:LINE-M2` | `{routeId, shortName, mode}` | Postgres `routes` | 24 h | Whoever reads it, on a miss | When the route changes in timetable maintenance | Postgres |
| Stop information | `stop:LAB06:CPH:STOP-NORREPORT` | `{stopId, name}` | Postgres `stops` | 24 h | Whoever reads it, on a miss | When the stop is renamed | Postgres |

For journey search outside the lab I would try **60 seconds**. Rush hour has many identical searches, so even 60 seconds saves a lot of MongoDB calls. A cancellation is visible after at most a minute, or right away if the key gets deleted. A result can still be out of date if:
- the MongoDB copy is behind Postgres,
- a trip is delayed (that doesn't delete any search key),
- or the race in section 5 writes an old result back.

Will two passengers searching a minute apart share a cache entry? Only if they send exactly the same city, stops, start and end. If the app uses "the next hour from now", 08:01-09:01 and 08:02-09:02 are different keys and nothing is shared. To share, the app should round the window, for example to whole hours.
