# Lecture 5: MongoDB journey search

Postgres is still the source of truth for routes, trips, products and tickets. I added MongoDB next to it, only as a read model for journey search. The lab only covers direct journeys between an exact origin and destination, and all times are UTC.

| What | File |
| --- | --- |
| Fixture and reset (from the teacher's starter) | [mongodb/setup.js](mongodb/setup.js), [mongodb/reset.js](mongodb/reset.js) |
| The search, shared by the other scripts | [mongodb/journey_search.js](mongodb/journey_search.js) |
| Schema validator check | [mongodb/validation.js](mongodb/validation.js) |
| Search and the test searches | [mongodb/search.js](mongodb/search.js) |
| The array query bug | [mongodb/search_bug.js](mongodb/search_bug.js) |
| Updating duplicated data | [mongodb/updates.js](mongodb/updates.js) |
| Document growth | [mongodb/growth.js](mongodb/growth.js) |
| One document per departure: build, and compare with the first model | [mongodb/build_by_trip.js](mongodb/build_by_trip.js), [mongodb/alternative.js](mongodb/alternative.js) |

The first commit in [pull request #2](https://github.com/ChristianVistiLyth/mobilityticketing-lecture/pull/2) is the teacher's starter as it was. The `.example` templates became the scripts above. `journey_search.js` and `build_by_trip.js` are new.

## Reproduce

```bash
docker compose up -d --wait mongo
export MSYS_NO_PATHCONV=1
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/reset.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/validation.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/search.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/search_bug.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/updates.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/growth.js
docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/alternative.js
```

`MSYS_NO_PATHCONV=1` is only needed in Git Bash on Windows. Without it, Git Bash turns `/scripts/...` into a Windows path and mongosh can't find the file.

`reset.js` loads the six fixture documents and empties `journey_search_by_trip`. `build_by_trip.js` builds that collection again from the fixture. `sh scripts/db-reset.sh` runs both.

`updates.js` and `alternative.js` reset the fixture themselves and rebuild `journey_search_by_trip` at the end, so the order doesn't matter. `search.js` and `search_bug.js` only read and expect the fixture.

## 1. Schema validator

The collection has a `$jsonSchema` validator. I copied document A and broke one field at a time:

```text
departureUtc as a string: rejected with code 121 (Document failed validation)
availableSeats -1: rejected with code 121 (Document failed validation)
documents stored with an INVALID id: 0
```

## 2. The search

`search()` in [journey_search.js](mongodb/journey_search.js) takes city, origin, destination, start and end. It is one aggregation:

1. `$match` on city and stops, plus `$elemMatch` so a document only matches if one departure is Scheduled and inside the window.
2. `$unwind` the departures, so every departure becomes its own row.
3. `$match` again on status and time. That throws away the other departures from the same document.
4. `$sort` by departure time, then trip id.
5. `$replaceWith` to get the result shape from the lab.

Start is inclusive (`$gte`) and end is exclusive (`$lt`). Before it touches the database, it rejects empty ids, invalid dates and `end <= start`.

The first search returns LAB05-T-OK, 06:20 to 06:40, 36.00 DKK and 10 seats:

```text
{
  cityId: 'CPH', routeId: 'LINE-M2', fromStopId: 'STOP-NORREPORT', toStopId: 'STOP-AIRPORT',
  tripId: 'LAB05-T-OK',
  departureUtc: ISODate('2026-10-02T06:20:00.000Z'), arrivalUtc: ISODate('2026-10-02T06:40:00.000Z'),
  availableSeats: 10, price: Decimal128('36.00'), currency: 'DKK'
}
```

All test searches give the expected result:

```text
PASS  Norreport to Airport, 06:00-07:00 -> ["LAB05-T-OK"]
PASS  End at 06:20 -> []
PASS  Start at 06:20 -> ["LAB05-T-OK"]
PASS  Airport to Norreport -> ["LAB05-T-E"]
PASS  Same search on 3 October -> ["LAB05-T-F"]
PASS  Destination STOP-NO-MATCH -> []
PASS  Invalid: end before start -> error: end must be after start
PASS  Invalid: end equal to start -> error: end must be after start
PASS  Invalid: empty origin -> error: fromStopId must be a non-empty string
```

LAB05-T-EDGE leaves at exactly 07:00, so it is not in the 06:00 to 07:00 window. T-EARLY is too early and T-CANCEL is cancelled.

## 3. A query that looks right, but isn't

With status and time as two separate conditions, document B matches:

```text
== 1. Status and time as two separate conditions on the array
[ 'LAB05:A', 'LAB05:B' ]
```

On an array, MongoDB checks each condition on its own. It is enough that *some* departure is Scheduled and *some* departure is in the window, and they don't have to be the same departure. In B, T-B1 is Scheduled but leaves at 05:55, and T-B2 leaves at 06:15 but is Cancelled. So none of B's departures should match.

The fix is `$elemMatch`, which puts both conditions on the same array element:

```text
== 3. Fixed with $elemMatch: both conditions on the same departure
[ 'LAB05:A' ]
```

My search uses `$elemMatch` in the first `$match` for this reason.

## 4. Updating duplicated data

LAB05-T-OK is stored twice: in A (Nørreport to Airport) and in C (Nørreport to Central). All the output is from [updates.js](mongodb/updates.js).

**Cancel every copy.** `updateMany` with `arrayFilters` gives `matchedCount: 2, modifiedCount: 2`, and both searches return `[]`.

**Run it again.** Now it gives `matchedCount: 2, modifiedCount: 0`. The filter only asks "does the document contain LAB05-T-OK", and both still do. But the status is already Cancelled, so `$set` writes the same value and MongoDB counts nothing as modified. Running it twice is harmless.

**Cancel only in A.** Now the two searches disagree about the same trip:

```text
{ toAirport: [], toCentral: [ 'LAB05-T-OK' ] }
```

A passenger going to Central can still find a trip that doesn't run. To repair it, I cancel every copy that is still Scheduled (`modifiedCount: 1`), and then both searches return `[]` again.

**Move the departure to 07:05-07:25.** The 06:00 to 07:00 search finds nothing. 07:00 to 08:00 finds T-EDGE and T-OK to the airport, and T-OK to Central. Both copies had to be moved.

**Change the price to 40.00 for CPH / LINE-M2.** This changes A, C, E and F (`modifiedCount: 4`). B is another route. D has the same route id `LINE-M2`, but it is in another city (`LAB-OTHER-CITY`). A route id is only unique inside a city, so the filter needs both `cityId` and `routeId`. The price here is only the search model's copy. Tickets in Postgres keep the price they were sold for, like TICKET-3 in lecture 4.

What I take from this: duplicated data makes reads easy, because each search only reads one document. But every change has to find and update every copy, and if one is missed the searches disagree and nothing warns you.

## 5. How large can the document get?

```text
document A as stored: 691 bytes, 4 departures
100 departures: 12307 bytes (123.1 bytes per departure)
1000 departures: 123007 bytes (123.0 bytes per departure)
each extra departure adds 123.0 bytes
departures before the 16 MB document limit: about 136400
```

The size grows linearly, about 123 bytes per departure. Even 1000 departures is only 120 KB, far from the 16 MB limit. But a document that keeps growing gets slower to read and update, because MongoDB rewrites the whole document. A search for one hour also reads every departure in the document.

How I would limit it: one document per stop pair *per service date*, which the model already has (`serviceDate`, document F is 3 October). Old dates get deleted. Then a document can never hold more than one day of departures.

## 6. One document per departure

[build_by_trip.js](mongodb/build_by_trip.js) builds `journey_search_by_trip` with one document per dated trip and stop pair, and [alternative.js](mongodb/alternative.js) compares it with the first model. The `_id` is `LAB05:` + city + route + origin + destination + trip, for example `LAB05:CPH:LINE-M2:STOP-NORREPORT:STOP-AIRPORT:LAB05-T-OK`. The same departure always gets the same id, so building the collection twice can't create duplicates.

```text
{ documents: 10, copiesOfLAB05_T_OK: 2 }
```

Document A from the first model becomes four documents. Each one holds a single departure on a single stop pair, with its own copy of the price:

```mermaid
flowchart LR
    A["journey_search, document A<br/>CPH, LINE-M2<br/>Nørreport → Airport, 2 Oct<br/>price 36.00 DKK<br/>departures: T-EARLY, T-CANCEL,<br/>T-OK, T-EDGE"]
    subgraph byTrip["journey_search_by_trip"]
        direction TB
        a1["Nørreport → Airport<br/>T-EARLY, Scheduled, 36.00"]
        a2["Nørreport → Airport<br/>T-CANCEL, Cancelled, 36.00"]
        a3["Nørreport → Airport<br/>T-OK, Scheduled, 36.00"]
        a4["Nørreport → Airport<br/>T-EDGE, Scheduled, 36.00"]
        a1 ~~~ a2 ~~~ a3 ~~~ a4
    end
    A -->|"build_by_trip.js"| byTrip
```

`searchByTrip()` is a plain `$match` on the fields plus a sort, with no array handling. Both models pass all the test searches and return identical results:

```text
== Same results from both models
all cases return identical results
```

Cancelling LAB05-T-OK in the new model is a normal `updateMany({ tripId: "LAB05-T-OK" }, ...)`. It changes 2 documents, the same number as before, but without `arrayFilters`.

```mermaid
flowchart LR
    C["Cancel LAB05-T-OK<br/>updateMany on tripId"]
    C --> d1["Nørreport → Airport<br/>T-OK, now Cancelled"]
    C --> d2["Nørreport → Central<br/>T-OK, now Cancelled"]
    d1 --> R["modifiedCount: 2<br/>both searches return nothing"]
    d2 --> R
```

The trip serves two stop pairs, so it has two copies, and the update has to reach both.

### Comparing the two models

| | `journey_search` (departures array) | `journey_search_by_trip` (one per departure) |
| --- | --- | --- |
| Writing the search | Harder. Needs `$elemMatch` and `$unwind`, and the array bug in section 3 is easy to make | Simple `$match` and `$sort` |
| Duplicated data | A trip is copied into each stop pair it serves. Price is stored once per document | A trip is copied into each stop pair too (still 2 copies of T-OK). Price is copied into every departure |
| When a trip changes | `arrayFilters` update, 2 documents | Plain update on `tripId`, 2 documents |
| When a price changes | 4 documents for CPH / LINE-M2 | 7 documents, one per departure |
| Growth | The document grows with every departure (123 bytes each) and needs a limit | Every document stays small. The collection gets more documents instead |

### Which model I would continue with

I would continue with `journey_search_by_trip`, one document per departure. Next week's Redis cache is built on it.

- **The search is easier to get right.** It is a plain `$match` on the departure's own fields, so the array mistake from section 3 can't happen.
- **The most common change is simple.** In a timetable, trips get cancelled or delayed all the time. In this model that is a normal update on `tripId`, with no `arrayFilters`.
- **No growth problem.** Each document is one departure, so it stays small however busy the route is.

The price is copied into every departure, so a price change touches more documents (7 instead of 4 here). I think that is fine, because prices change rarely and trips change every day. A trip that serves several stop pairs is still copied once per pair, so a cancellation still has to reach every copy, just like in the first model.

An index on `cityId`, `fromStopId`, `toStopId` and `departureUtc` would let MongoDB use the index for both the filter and the sort. I haven't added it, because indexes come in a later lecture.
