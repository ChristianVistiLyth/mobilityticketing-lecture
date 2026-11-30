// The other document boundary: one document per dated trip and stop pair in
// journey_search_by_trip. Starts from a fresh fixture and builds the collection from it.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/alternative.js
load("/scripts/lecture05/journey_search.js");
load("/scripts/lecture05/setup.js");
const m = db.getSiblingDB("mobility");

if (!m.getCollectionNames().includes("journey_search_by_trip")) {
  m.createCollection("journey_search_by_trip");
} else {
  m.journey_search_by_trip.deleteMany({
    $or: [
      { _id: /^LAB05:/ },
      { tripId: /^LAB05-/ },
    ],
  });
}

const journeys = m.journey_search.find({ _id: /^LAB05:/ }).toArray();

const byTrip = [];
for (const journey of journeys) {
  for (const departure of journey.departures) {
    byTrip.push({
      // city + route + origin + destination + trip identifies one searchable departure.
      _id: `LAB05:${journey.cityId}:${journey.routeId}:${journey.fromStopId}:${journey.toStopId}:${departure.tripId}`,
      cityId: journey.cityId,
      routeId: journey.routeId,
      fromStopId: journey.fromStopId,
      toStopId: journey.toStopId,
      serviceDate: journey.serviceDate,
      tripId: departure.tripId,
      departureUtc: departure.departureUtc,
      arrivalUtc: departure.arrivalUtc,
      status: departure.status,
      availableSeats: departure.availableSeats,
      price: journey.price,
      currency: journey.currency,
      schemaVersion: NumberInt(1),
    });
  }
}
m.journey_search_by_trip.insertMany(byTrip);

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

if (!(firstPassed && secondPassed && same)) {
  quit(1);
}
