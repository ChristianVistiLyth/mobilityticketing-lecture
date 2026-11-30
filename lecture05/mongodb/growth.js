// How large does one journey document get with many departures?
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/growth.js
const m = db.getSiblingDB("mobility");

const original = m.journey_search.findOne({
  _id: "LAB05:A",
});

function measure(id = "LAB05:GROWTH") {
  return m.journey_search
    .aggregate([
      { $match: { _id: id } },
      { $project: { _id: 0, bytes: { $bsonSize: "$$ROOT" }, departures: { $size: "$departures" } } },
    ])
    .toArray()[0];
}

function growTo(count) {
  const growth = {
    ...original,
    _id: "LAB05:GROWTH",
  };
  growth.departures = Array.from({ length: count }, (_, i) => ({
    ...original.departures[0],
    tripId: `LAB05-GROWTH-${i}`,
  }));
  m.journey_search.replaceOne({ _id: "LAB05:GROWTH" }, growth, { upsert: true });
  return measure();
}

m.journey_search.deleteOne({ _id: "LAB05:GROWTH" });
const a = measure("LAB05:A");
print(`document A as stored: ${a.bytes} bytes, ${a.departures} departures`);

const sizes = [growTo(100), growTo(1000)];
for (const s of sizes) {
  print(`${s.departures} departures: ${s.bytes} bytes (${(s.bytes / s.departures).toFixed(1)} bytes per departure)`);
}
const perDeparture = (sizes[1].bytes - sizes[0].bytes) / (sizes[1].departures - sizes[0].departures);
print(`each extra departure adds ${perDeparture.toFixed(1)} bytes`);
print(`departures before the 16 MB document limit: about ${Math.floor((16 * 1024 * 1024) / perDeparture)}`);

m.journey_search.deleteOne({ _id: "LAB05:GROWTH" });
print("removed LAB05:GROWTH again");
