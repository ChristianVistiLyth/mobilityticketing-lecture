-- Variant 6: optimistic check. Read the count without a lock, then update only if the count is
-- still the value that was read and a seat is still free. If another booking changed the count
-- in between, the update finds zero rows and the caller has to retry in a new transaction.
-- The schema has no version column, so the count itself is the thing being compared.
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    trip lab09.trips%ROWTYPE;
    new_id bigint;
BEGIN
    SELECT * INTO trip FROM lab09.trips WHERE id = p_trip_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'LS003', MESSAGE = format('Trip %s does not exist', p_trip_id);
    ELSIF trip.status <> 'Scheduled' THEN
        RAISE EXCEPTION USING ERRCODE = 'LS002', MESSAGE = format('Trip %s is cancelled', p_trip_id);
    ELSIF trip.reserved_seats >= trip.capacity THEN
        RAISE EXCEPTION USING ERRCODE = 'LS001', MESSAGE = format('Trip %s is full', p_trip_id);
    END IF;

    UPDATE lab09.trips
    SET reserved_seats = reserved_seats + 1
    WHERE id = p_trip_id
      AND reserved_seats = trip.reserved_seats
      AND status = 'Scheduled'
      AND reserved_seats < capacity;
    IF NOT FOUND THEN
        -- Not necessarily full: the count only changed since we read it.
        RAISE EXCEPTION USING ERRCODE = 'LS005',
            MESSAGE = format('Trip %s changed after it was read (saw %s reserved). Retry.', p_trip_id, trip.reserved_seats);
    END IF;

    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    RETURNING id INTO new_id;
    RETURN new_id;
END;
$$;
