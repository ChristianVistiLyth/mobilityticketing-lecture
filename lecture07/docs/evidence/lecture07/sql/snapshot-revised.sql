-- Parameters: {"@__planId_0":"revised"}
SELECT t.id, t.from_utc, t.to_utc, t.published_at_utc, p0.route_id, p0.route_name, p0.scheduled_trip_count, p0.next_departure_utc, p0.plan_id, p0.position
FROM (
    SELECT p.id, p.from_utc, p.to_utc, p.published_at_utc
    FROM lab07.published_plans AS p
    WHERE p.id = @__planId_0
    LIMIT 2
) AS t
LEFT JOIN lab07.published_plan_rows AS p0 ON t.id = p0.plan_id
ORDER BY t.id, p0.position