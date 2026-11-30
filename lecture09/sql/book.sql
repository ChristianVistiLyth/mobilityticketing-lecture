-- Final booking function: request-ID replay plus the conditional update from variant 2.
-- It runs in the caller's transaction and never commits. Rejections raise these SQLSTATEs:
--   LS001 trip full, LS002 trip cancelled, LS003 trip missing,
--   LS004 request ID already used for another passenger or trip, 22023 blank input.

-- The booking already stored for this request ID: its id when passenger and trip match,
-- NULL when there is none, and LS004 when the ID belongs to another passenger or trip.
-- Each call is a new statement, so under READ COMMITTED it sees bookings committed meanwhile.
CREATE OR REPLACE FUNCTION lab09.existing_booking(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    existing lab09.bookings%ROWTYPE;
BEGIN
    SELECT * INTO existing FROM lab09.bookings WHERE request_id = p_request_id;
    IF NOT FOUND THEN
        RETURN NULL;
    ELSIF existing.passenger_id = p_passenger_id AND existing.trip_id = p_trip_id THEN
        RETURN existing.id;
    END IF;
    RAISE EXCEPTION USING ERRCODE = 'LS004',
        MESSAGE = format('Request %s already belongs to another booking', p_request_id);
END;
$$;

CREATE OR REPLACE FUNCTION lab09.book(
    p_request_id text,
    p_passenger_id text,
    p_trip_id text
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    booking_id bigint;
BEGIN
    IF coalesce(btrim(p_request_id), '') = '' OR coalesce(btrim(p_passenger_id), '') = ''
       OR coalesce(btrim(p_trip_id), '') = '' THEN
        RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Request, passenger and trip IDs must not be empty';
    END IF;

    -- 1. A request that already succeeded gets its original booking back, also when the trip is
    --    full or cancelled now.
    booking_id := lab09.existing_booking(p_request_id, p_passenger_id, p_trip_id);
    IF booking_id IS NOT NULL THEN
        RETURN booking_id;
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
            -- A concurrent call with the same request ID may have taken the last seat and committed
            -- while this call waited for the trip row. Then this is a retry, not a full trip.
            -- (Found by the AI review, experiment 7.)
            booking_id := lab09.existing_booking(p_request_id, p_passenger_id, p_trip_id);
            IF booking_id IS NOT NULL THEN
                RETURN booking_id;
            END IF;
            -- Zero rows only says "not bookable". These reads are only for the error message.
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
        RETURNING id INTO booking_id;
        RETURN booking_id;
    EXCEPTION WHEN unique_violation THEN
        -- Another call with the same request ID committed first. Use its booking.
        booking_id := lab09.existing_booking(p_request_id, p_passenger_id, p_trip_id);
        IF booking_id IS NULL THEN
            -- Not visible in this snapshot (REPEATABLE READ or SERIALIZABLE). Retry the transaction.
            RAISE EXCEPTION USING ERRCODE = '40001',
                MESSAGE = format('Request %s was booked by a concurrent transaction. Retry.', p_request_id);
        END IF;
        RETURN booking_id;
    END;
END;
$$;
