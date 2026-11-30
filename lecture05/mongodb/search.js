// Journey search on journey_search. Run reset.js first.
//   docker compose exec -T mongo mongosh --quiet --file /scripts/lecture05/search.js
load("/scripts/lecture05/journey_search.js");

const start = ISODate("2026-10-02T06:00:00Z");
const end = ISODate("2026-10-02T07:00:00Z");

print("== First search: CPH, STOP-NORREPORT to STOP-AIRPORT, 2026-10-02 06:00-07:00");
printjson(search("CPH", "STOP-NORREPORT", "STOP-AIRPORT", start, end));

if (!runSearchCases("Test searches", search)) {
  quit(1);
}
