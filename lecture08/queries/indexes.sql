-- Experimental indexes for the departure search. Only one candidate is active at a time.
-- Every run first drops all of my experimental indexes, so a candidate is always tested alone.
-- The primary-key index is part of the starting schema and stays.
drop index if exists lab08.trips_route_idx;
drop index if exists lab08.trips_route_scheduled_departure_idx;

-- Candidate 1: route only. Finds the route's rows, but they still have to be filtered and sorted.
-- create index trips_route_idx on lab08.trips (route_id);

-- Candidate 2: route, then departure and id in the same order as the ORDER BY, and only
-- Scheduled trips. The rows come out of the index already filtered and sorted, so LIMIT 20
-- can stop after 20 entries.
create index trips_route_scheduled_departure_idx on lab08.trips (route_id, scheduled_departure_utc, id)
    where status = 'Scheduled';
