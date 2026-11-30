-- The final function as it was before the AI review (experiment 7). Kept for the record.
-- The review found that a concurrent retry of the request that took the last seat got LS001.
-- sql/book.sql is the fixed version.
-- Final booking function: request-ID replay plus the conditional update from variant 2.
-- It runs in the caller's transaction and never commits. Rejections raise these SQLSTATEs:
--   LS001 trip full, LS002 trip cancelled, LS003 trip missing,
--   LS004 request ID already used for another passenger or trip, 22023 blank input.
CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    existing lab09.bookings%ROWTYPE;
    new_id bigint;
BEGIN
    IF coalesce(btrim(p_request_id), '') = '' OR coalesce(btrim(p_passenger_id), '') = ''
       OR coalesce(btrim(p_trip_id), '') = '' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Request, passenger and trip IDs must not be empty';
    END IF;

    -- 1. A request that already succeeded gets its original booking back, also when the trip is
    --    full or cancelled now. The same request ID for anything else is a conflict.
    SELECT * INTO existing FROM lab09.bookings WHERE request_id = p_request_id;
    IF FOUND THEN
        IF existing.passenger_id = p_passenger_id AND existing.trip_id = p_trip_id THEN
            RETURN existing.id;
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'LS004',
            MESSAGE = format('Request %s already belongs to another booking', p_request_id);
    END IF;

    -- The block is a savepoint: if the insert hits the unique request ID, the seat taken
    -- by the UPDATE above it is undone together with the insert.
    BEGIN
        -- 2. The capacity decision is this one statement.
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

        -- 3. The booking. request_id is UNIQUE, so the database stops a second booking for the
        --    same request even when two calls passed step 1 at the same time.
        INSERT INTO lab09.bookings (request_id, passenger_id, trip_id)
        VALUES (p_request_id, p_passenger_id, p_trip_id)
        RETURNING id INTO new_id;
        RETURN new_id;
    EXCEPTION WHEN unique_violation THEN
        -- Another call with the same request ID committed first. Use its booking.
        SELECT * INTO existing FROM lab09.bookings WHERE request_id = p_request_id;
        IF NOT FOUND THEN
            -- Not visible in this snapshot (REPEATABLE READ or SERIALIZABLE). Retry the transaction.
            RAISE EXCEPTION USING ERRCODE = '40001',
                MESSAGE = format('Request %s was booked by a concurrent transaction. Retry.', p_request_id);
        ELSIF existing.passenger_id = p_passenger_id AND existing.trip_id = p_trip_id THEN
            RETURN existing.id;
        END IF;
        RAISE EXCEPTION USING ERRCODE = 'LS004',
            MESSAGE = format('Request %s already belongs to another booking', p_request_id);
    END;
END;
$$;
