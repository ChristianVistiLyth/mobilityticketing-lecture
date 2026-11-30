// Builds journey_search_by_trip from the LAB05 documents in journey_search:
// one document per dated trip and stop pair. Safe to run again, it replaces its own documents.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/build_by_trip.js
(() => {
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
  if (byTrip.length > 0) {
    m.journey_search_by_trip.insertMany(byTrip);
  }
  printjson({ byTripDocuments: m.journey_search_by_trip.countDocuments({ _id: /^LAB05:/ }) });
})();
