// Two invalid inserts. Both should be rejected by the schema validator with error 121.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/validation.js
const m = db.getSiblingDB("mobility");
const valid = m.journey_search.findOne({ _id: "LAB05:A" });

// Copy of document A with its own departures, so changing one copy leaves the other alone.
function copyOfA(id) {
  return { ...valid, _id: id, departures: valid.departures.map((d) => ({ ...d })) };
}

function tryInsert(label, doc) {
  try {
    m.journey_search.insertOne(doc);
    m.journey_search.deleteOne({ _id: doc._id });
    print(`${label}: inserted, expected a validation error`);
    return false;
  } catch (e) {
    print(`${label}: rejected with code ${e.code} (${e.message})`);
    return e.code === 121;
  }
}

const stringTime = copyOfA("LAB05:INVALID-TIME");
stringTime.departures[0].departureUtc = "2026-10-02T06:20:00Z";

const negativeSeats = copyOfA("LAB05:INVALID-SEATS");
negativeSeats.departures[0].availableSeats = NumberInt(-1);

const results = [
  tryInsert("departureUtc as a string", stringTime),
  tryInsert("availableSeats -1", negativeSeats),
];
print(`documents stored with an INVALID id: ${m.journey_search.countDocuments({ _id: /INVALID/ })}`);

if (results.includes(false)) {
  quit(1);
}
