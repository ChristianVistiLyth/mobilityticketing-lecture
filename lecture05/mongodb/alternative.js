// The other document boundary: one document per dated trip and stop pair in
// journey_search_by_trip. Starts from a fresh fixture, builds the collection with
// build_by_trip.js, compares both models and rebuilds the collection at the end.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/alternative.js
load("/scripts/lecture05/journey_search.js");
load("/scripts/lecture05/setup.js");
load("/scripts/lecture05/build_by_trip.js");
const m = db.getSiblingDB("mobility");

print("== Documents in journey_search_by_trip");
printjson({
  documents: m.journey_search_by_trip.countDocuments({ _id: /^LAB05:/ }),
  copiesOfLAB05_T_OK: m.journey_search_by_trip.countDocuments({ tripId: "LAB05-T-OK" }),
});
printjson(m.journey_search_by_trip.findOne({ tripId: "LAB05-T-OK", toStopId: "STOP-AIRPORT" }));

const firstPassed = runSearchCases("Test searches on journey_search", search);
const secondPassed = runSearchCases("Test searches on journey_search_by_trip", searchByTrip);

print("== Same results from both models");
let same = true;
for (const c of searchCases) {
  const a = JSON.stringify(runCase(search, c));
  const b = JSON.stringify(runCase(searchByTrip, c));
  if (a !== b) {
    same = false;
    print(`DIFFERENT  ${c.name}`);
  }
}
print(same ? "all cases return identical results" : "some cases differ");

print("== Cancel LAB05-T-OK in the new model");
printjson(m.journey_search_by_trip.updateMany({ tripId: "LAB05-T-OK" }, { $set: { status: "Cancelled" } }));
printjson(
  m.journey_search_by_trip
    .find({ tripId: "LAB05-T-OK" }, { _id: 1, status: 1 })
    .toArray(),
);
printjson({
  toAirport: searchByTrip("CPH", "STOP-NORREPORT", "STOP-AIRPORT", ISODate("2026-10-02T06:00:00Z"), ISODate("2026-10-02T07:00:00Z")).map((r) => r.tripId),
  toCentral: searchByTrip("CPH", "STOP-NORREPORT", "STOP-CENTRAL", ISODate("2026-10-02T06:00:00Z"), ISODate("2026-10-02T07:00:00Z")).map((r) => r.tripId),
});

print("== Rebuild journey_search_by_trip from the fixture");
load("/scripts/lecture05/build_by_trip.js");

if (!(firstPassed && secondPassed && same)) {
  quit(1);
}
