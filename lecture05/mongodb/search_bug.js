// A query that looks right but isn't. Run reset.js first.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/search_bug.js
const m = db.getSiblingDB("mobility");

const start = ISODate("2026-10-02T06:00:00Z");
const end = ISODate("2026-10-02T07:00:00Z");
const route = { cityId: "CPH", fromStopId: "STOP-NORREPORT", toStopId: "STOP-AIRPORT" };
const ids = (query) => m.journey_search.find(query, { _id: 1 }).toArray().map((d) => d._id);

print("== 1. Status and time as two separate conditions on the array");
const buggy = {
  ...route,
  "departures.status": "Scheduled",
  "departures.departureUtc": { $gte: start, $lt: end },
};
printjson(ids(buggy));

print("== 2. Why document B matches: each condition is met by a different departure");
for (const d of m.journey_search.findOne({ _id: "LAB05:B" }).departures) {
  printjson({
    tripId: d.tripId,
    departureUtc: d.departureUtc,
    status: d.status,
    matchesStatus: d.status === "Scheduled",
    matchesTime: d.departureUtc >= start && d.departureUtc < end,
  });
}

print("== 3. Fixed with $elemMatch: both conditions on the same departure");
const fixed = {
  ...route,
  departures: { $elemMatch: { status: "Scheduled", departureUtc: { $gte: start, $lt: end } } },
};
printjson(ids(fixed));
