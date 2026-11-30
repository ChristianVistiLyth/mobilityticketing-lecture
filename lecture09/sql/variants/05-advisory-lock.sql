-- Variant 5: transaction advisory lock. Every booking path takes the lock (9009, trip key) before
-- reading availability, and PostgreSQL releases it at commit or rollback. It only protects code
-- that follows the same convention: the database doesn't connect the lock to the trips table.
-- Trip keys: T-LAST = 1, T-TWO = 2, T-CANCELLED = 3, T-OTHER = 4.
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    lock_key integer;
    trip lab09.trips%ROWTYPE;
    new_id bigint;
BEGIN
    lock_key := CASE p_trip_id
        WHEN 'T-LAST' THEN 1
        WHEN 'T-TWO' THEN 2
        WHEN 'T-CANCELLED' THEN 3
        WHEN 'T-OTHER' THEN 4
    END;
    IF lock_key IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'LS003', MESSAGE = format('Trip %s does not exist', p_trip_id);
    END IF;
    PERFORM pg_advisory_xact_lock(9009, lock_key);

    SELECT * INTO trip FROM lab09.trips WHERE id = p_trip_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'LS003', MESSAGE = format('Trip %s does not exist', p_trip_id);
    ELSIF trip.status <> 'Scheduled' THEN
        RAISE EXCEPTION USING ERRCODE = 'LS002', MESSAGE = format('Trip %s is cancelled', p_trip_id);
    ELSIF trip.reserved_seats >= trip.capacity THEN
        RAISE EXCEPTION USING ERRCODE = 'LS001', MESSAGE = format('Trip %s is full', p_trip_id);
    END IF;

    UPDATE lab09.trips SET reserved_seats = reserved_seats + 1 WHERE id = p_trip_id;
    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    RETURNING id INTO new_id;
    RETURN new_id;
END;
$$;
