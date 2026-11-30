-- The baseline converted every row's departure to a date before comparing, so no index on
-- scheduled_departure_utc could be used. Here the column is left alone and compared with a
-- UTC range: midnight at the start of the day is included, midnight of the next day is not.
-- date::timestamp at time zone 'UTC' gives that midnight in UTC, whatever the session timezone is.
-- query_day is a UTC calendar date. result_limit is 20, or NULL for the full-day check.
select id, route_id, scheduled_departure_utc, status
from lab08.trips
where route_id = :'route_id'
  and status = 'Scheduled'
  and scheduled_departure_utc >= (:'query_day'::date)::timestamp at time zone 'UTC'
  and scheduled_departure_utc < (:'query_day'::date + 1)::timestamp at time zone 'UTC'
order by scheduled_departure_utc, id
limit :result_limit;
