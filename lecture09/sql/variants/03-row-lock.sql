-- Variant 3: explicit row lock. SELECT ... FOR UPDATE locks the trip row before reading
-- availability, so a second booking of the same trip waits here until the first transaction ends.
-- Bookings of other trips don't wait.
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
    SELECT * INTO trip FROM lab09.trips WHERE id = p_trip_id FOR UPDATE;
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
