// Shared journey search for lecture 5. The other scripts load this file with
//   load('/scripts/lecture05/journey_search.js');
// It only defines functions and the test cases, nothing runs on load.

function checkSearchInput(cityId, fromStopId, toStopId, start, end) {
  for (const [name, value] of Object.entries({ cityId, fromStopId, toStopId })) {
    if (typeof value !== "string" || value.trim() === "") {
      throw new Error(`${name} must be a non-empty string`);
    }
  }
  if (!(start instanceof Date) || isNaN(start) || !(end instanceof Date) || isNaN(end)) {
    throw new Error("start and end must be valid dates");
  }
  if (end <= start) {
    throw new Error("end must be after start");
  }
}

// Same result shape for both models. departure is the path to the departure fields.
function searchResultShape(departure) {
  return {
    cityId: "$cityId",
    routeId: "$routeId",
    fromStopId: "$fromStopId",
    toStopId: "$toStopId",
    tripId: `$${departure}tripId`,
    departureUtc: `$${departure}departureUtc`,
    arrivalUtc: `$${departure}arrivalUtc`,
    availableSeats: `$${departure}availableSeats`,
    price: "$price",
    currency: "$currency",
  };
}

// Model 1: journey_search, one document per stop pair and day with a departures array.
function search(cityId, fromStopId, toStopId, start, end) {
  checkSearchInput(cityId, fromStopId, toStopId, start, end);
  const eligible = { status: "Scheduled", departureUtc: { $gte: start, $lt: end } };
  return db.getSiblingDB("mobility").journey_search
    .aggregate([
      // Only documents where one departure meets both conditions.
      { $match: { cityId, fromStopId, toStopId, departures: { $elemMatch: eligible } } },
      // Then one row per departure, and keep only the eligible ones.
      { $unwind: "$departures" },
      { $match: { "departures.status": eligible.status, "departures.departureUtc": eligible.departureUtc } },
      { $sort: { "departures.departureUtc": 1, "departures.tripId": 1 } },
      { $replaceWith: searchResultShape("departures.") },
    ])
    .toArray();
}

// Model 2: journey_search_by_trip, one document per dated trip and stop pair.
function searchByTrip(cityId, fromStopId, toStopId, start, end) {
  checkSearchInput(cityId, fromStopId, toStopId, start, end);
  return db.getSiblingDB("mobility").journey_search_by_trip
    .aggregate([
      { $match: { cityId, fromStopId, toStopId, status: "Scheduled", departureUtc: { $gte: start, $lt: end } } },
      { $sort: { departureUtc: 1, tripId: 1 } },
      { $replaceWith: searchResultShape("") },
    ])
    .toArray();
}

// The test searches from the lab. expected is the list of trip ids, or "error".
var searchCases = [
  { name: "Norreport to Airport, 06:00-07:00", args: ["CPH", "STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"], expected: ["LAB05-T-OK"] },
  { name: "End at 06:20", args: ["CPH", "STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T06:20:00Z"], expected: [] },
  { name: "Start at 06:20", args: ["CPH", "STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T06:20:00Z", "2026-10-02T07:00:00Z"], expected: ["LAB05-T-OK"] },
  { name: "Airport to Norreport", args: ["CPH", "STOP-AIRPORT", "STOP-NORREPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"], expected: ["LAB05-T-E"] },
  { name: "Same search on 3 October", args: ["CPH", "STOP-NORREPORT", "STOP-AIRPORT", "2026-10-03T06:00:00Z", "2026-10-03T07:00:00Z"], expected: ["LAB05-T-F"] },
  { name: "Destination STOP-NO-MATCH", args: ["CPH", "STOP-NORREPORT", "STOP-NO-MATCH", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"], expected: [] },
  { name: "Invalid: end before start", args: ["CPH", "STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T07:00:00Z", "2026-10-02T06:00:00Z"], expected: "error" },
  { name: "Invalid: end equal to start", args: ["CPH", "STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T06:00:00Z"], expected: "error" },
  { name: "Invalid: empty origin", args: ["CPH", "", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"], expected: "error" },
];

function runCase(searchFn, c) {
  const [cityId, from, to, start, end] = c.args;
  try {
    return searchFn(cityId, from, to, ISODate(start), ISODate(end));
  } catch (e) {
    return { error: e.message };
  }
}

// Prints one line per case and returns true when every case got the expected result.
function runSearchCases(label, searchFn) {
  print(`== ${label}`);
  let allPassed = true;
  for (const c of searchCases) {
    const result = runCase(searchFn, c);
    const got = Array.isArray(result) ? result.map((r) => r.tripId) : "error";
    const passed = JSON.stringify(got) === JSON.stringify(c.expected);
    allPassed = allPassed && passed;
    const detail = Array.isArray(result) ? JSON.stringify(got) : `error: ${result.error}`;
    print(`${passed ? "PASS" : "FAIL"}  ${c.name} -> ${detail}`);
  }
  return allPassed;
}
