-- Task 1, second part: the unsafe write, but the counter is incremented in the database
-- instead of written from the stale value. There is still no capacity condition in the WHERE.
-- Same variables as unsafe-write.sql. The supplied unsafe scripts stay unchanged.
\if :can_book
UPDATE lab09.trips
SET reserved_seats = reserved_seats + 1
WHERE id = :'trip_id';

INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
VALUES (:'request_id', :'passenger_id', :'trip_id')
RETURNING id;
\else
\echo The read found no available seat. No booking was written.
\endif
