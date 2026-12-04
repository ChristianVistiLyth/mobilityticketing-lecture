# Lecture 8: Query optimization of the departure search

The teacher's lecture 8 starter: PostgreSQL 17 in Docker with 120,008 trips and two copies of the validation history. It has its own compose file and runs on its own.

| What | File |
| --- | --- |
| Results, decisions, AI second opinion, partitioning | [docs/evidence.md](docs/evidence.md) |
| My rewrite of the departure query | [queries/candidate.sql](queries/candidate.sql) |
| The two index candidates (one active at a time) | [queries/indexes.sql](queries/indexes.sql) |
| Plan files from every measurement | [docs/](docs/) |

The first commit in [pull request #8](https://github.com/ChristianVistiLyth/mobilityticketing-lecture/pull/8) is the starter as it was. I changed `candidate.sql` and `indexes.sql`, filled in `docs/evidence.md`, added the plan files and replaced the starter README with this one. `baseline.sql`, `setup.sql` and `run.sh` are unchanged, as the starter asks.

## Run it

You need Docker Desktop. In Git Bash on Windows, run `export MSYS_NO_PATHCONV=1` first, otherwise Git Bash rewrites `/lab/run.sh` into a Windows path.

```bash
cd lecture08
docker compose up -d --wait postgres
docker compose exec -T postgres bash /lab/run.sh reset
docker compose exec -T postgres bash /lab/run.sh check
docker compose exec -T postgres bash /lab/run.sh measure baseline R-7
docker compose exec -T postgres bash /lab/run.sh measure candidate R-7
docker compose exec -T postgres bash /lab/run.sh indexes
docker compose exec -T postgres bash /lab/run.sh measure candidate R-7
docker compose exec -T postgres bash /lab/run.sh partitions
```

`reset` also removes my index, so measure the baseline and the rewrite before running `indexes`. `indexes` drops my experimental indexes and creates the active candidate, which is the chosen index. To test the route-only index, swap the comments in `queries/indexes.sql`.

Run `partitions` a couple of minutes after `reset`. Right after a reset PostgreSQL hasn't vacuumed the new tables yet, so the October count on the plain table becomes a Seq Scan (765 buffers) instead of the Index Only Scan in the evidence. Once autovacuum has run, the plans match. The counts are the same either way.

## In short

- The baseline converts every row's departure to a date, so it reads the whole table (1,001 pages), throws away 99.97% of the rows for R-7 (99.17% for R-0) and sorts.
- Comparing the column with a UTC range `[midnight, next midnight)` gives the same rows and lets an index be used.
- My index `(route_id, scheduled_departure_utc, id) where status = 'Scheduled'` matches the filter and the `ORDER BY`. The search then becomes an Index Scan that stops after 20 entries: R-7 went from 60.7 ms to 0.17 ms, and R-0 from 39.5 ms to 0.19 ms.
- The cost is a 4408 kB index, and more work on every reschedule and cancellation.
- Monthly partitions don't speed up these two reads, but they make it cheap to remove an old month.
