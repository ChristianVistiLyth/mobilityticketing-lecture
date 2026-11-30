// Changing duplicated data. LAB05-T-OK is stored in document A (to the airport)
// and document C (to Central). Each part starts from a fresh fixture.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/updates.js
load("/scripts/lecture05/journey_search.js");
const m = db.getSiblingDB("mobility");

const reset = () => load("/scripts/lecture05/setup.js");
const morning = [ISODate("2026-10-02T06:00:00Z"), ISODate("2026-10-02T07:00:00Z")];
const later = [ISODate("2026-10-02T07:00:00Z"), ISODate("2026-10-02T08:00:00Z")];
const tripIds = (rows) => rows.map((r) => r.tripId);
const toAirport = (window) => tripIds(search("CPH", "STOP-NORREPORT", "STOP-AIRPORT", ...window));
const toCentral = (window) => tripIds(search("CPH", "STOP-NORREPORT", "STOP-CENTRAL", ...window));

// Where LAB05-T-OK is stored, and its status and times in each copy.
function copiesOfTrip() {
  return m.journey_search
    .aggregate([
      { $match: { _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" } },
      { $unwind: "$departures" },
      { $match: { "departures.tripId": "LAB05-T-OK" } },
      { $project: { _id: 1, status: "$departures.status", departureUtc: "$departures.departureUtc", arrivalUtc: "$departures.arrivalUtc" } },
    ])
    .toArray();
}

const cancelTrip = { $set: { "departures.$[trip].status": "Cancelled" } };
const tripFilter = { arrayFilters: [{ "trip.tripId": "LAB05-T-OK" }] };

print("== 1. Cancel every copy of LAB05-T-OK");
reset();
printjson(m.journey_search.updateMany({ _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" }, cancelTrip, tripFilter));
printjson({ toAirport: toAirport(morning), toCentral: toCentral(morning) });

print("== 1b. Same update again");
printjson(m.journey_search.updateMany({ _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" }, cancelTrip, tripFilter));

print("== 2. Cancel only the copy in document A");
reset();
printjson(m.journey_search.updateOne({ _id: "LAB05:A" }, cancelTrip, tripFilter));
printjson({ toAirport: toAirport(morning), toCentral: toCentral(morning) });
printjson(copiesOfTrip());

print("== 2b. Repair: cancel the copies that are still Scheduled");
printjson(
  m.journey_search.updateMany(
    { _id: /^LAB05:/, departures: { $elemMatch: { tripId: "LAB05-T-OK", status: "Scheduled" } } },
    cancelTrip,
    tripFilter,
  ),
);
printjson({ toAirport: toAirport(morning), toCentral: toCentral(morning) });

print("== 3. Move every copy to 07:05-07:25");
reset();
printjson(
  m.journey_search.updateMany(
    { _id: /^LAB05:/, "departures.tripId": "LAB05-T-OK" },
    {
      $set: {
        "departures.$[trip].departureUtc": ISODate("2026-10-02T07:05:00Z"),
        "departures.$[trip].arrivalUtc": ISODate("2026-10-02T07:25:00Z"),
      },
    },
    tripFilter,
  ),
);
printjson({
  toAirport0600to0700: toAirport(morning),
  toAirport0700to0800: toAirport(later),
  toCentral0700to0800: toCentral(later),
});

print("== 4. Price 36.00 -> 40.00 for CPH / LINE-M2");
reset();
printjson(
  m.journey_search.updateMany(
    { _id: /^LAB05:/, cityId: "CPH", routeId: "LINE-M2" },
    { $set: { price: NumberDecimal("40.00") } },
  ),
);
printjson(
  m.journey_search
    .find({ _id: /^LAB05:/ }, { _id: 1, cityId: 1, routeId: 1, price: 1 })
    .sort({ _id: 1 })
    .toArray(),
);

print("== Back to the fixture, and rebuild journey_search_by_trip from it");
reset();
load("/scripts/lecture05/build_by_trip.js");
