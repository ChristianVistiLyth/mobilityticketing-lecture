-- Variant 2: conditional update. The UPDATE itself makes the capacity decision: it only adds a
-- seat when the trip is Scheduled and not full. Under READ COMMITTED, a second UPDATE of the
-- same row waits for the first transaction and then checks the WHERE again on the new row.
-- No request-ID handling yet (that is added in sql/book.sql).
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    new_id bigint;
BEGIN
    UPDATE lab09.trips
    SET reserved_seats = reserved_seats + 1
    WHERE id = p_trip_id
      AND status = 'Scheduled'
      AND reserved_seats < capacity;

    IF NOT FOUND THEN
        -- Zero rows only says "not bookable". This read is only for the error message.
        IF NOT EXISTS (SELECT FROM lab09.trips WHERE id = p_trip_id) THEN
            RAISE EXCEPTION USING ERRCODE = 'LS003', MESSAGE = format('Trip %s does not exist', p_trip_id);
        ELSIF EXISTS (SELECT FROM lab09.trips WHERE id = p_trip_id AND status <> 'Scheduled') THEN
            RAISE EXCEPTION USING ERRCODE = 'LS002', MESSAGE = format('Trip %s is cancelled', p_trip_id);
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'LS001', MESSAGE = format('Trip %s is full', p_trip_id);
    END IF;

    INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
    VALUES (p_request_id, p_passenger_id, p_trip_id)
    RETURNING id INTO new_id;
    RETURN new_id;
END;
$$;
