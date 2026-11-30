-- Published dispatch plans. A plan is a copy of the live board at publication time:
-- one header row for the plan, and one row per route with the values that were shown.
-- The rows have no foreign key to routes or trips on purpose. Renames and cancellations
-- must not reach a plan that is already published.
create table lab07.published_plans (
    id text primary key check (btrim(id) <> ''),
    from_utc timestamptz not null,
    to_utc timestamptz not null,
    published_at_utc timestamptz not null,
    check (to_utc > from_utc)
);
create table lab07.published_plan_rows (
    plan_id text not null references lab07.published_plans(id),
    position integer not null check (position > 0),
    route_id text not null,
    route_name text not null,
    scheduled_trip_count integer not null check (scheduled_trip_count >= 0),
    next_departure_utc timestamptz,
    primary key (plan_id, position)
);
