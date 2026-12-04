# Query optimization notes

Every number is from the plan files in this folder. Each `measure` is one warm-up and five `EXPLAIN (ANALYZE, BUFFERS)` runs. I sorted the five `Execution Time` values and took the middle one as the median, and the smallest and largest as the range. The buffers are from the top node of the first measured run. In these runs there were no `shared read` buffers, because everything was in PostgreSQL's cache.

| Route | Query / active index | Median ms | Range ms | Scan / filter / sort observation | Top-node shared hit / read buffers | Check passes? |
| --- | --- | --- | --- | --- | --- | --- |
| R-7 | Baseline / primary key only | 60.716 | 56.798-64.506 | Seq Scan of the whole table, 119,970 rows removed by the filter, then a sort of the 38 left | 1007 / 0 | Yes |
| R-7 | Rewrite / primary key only | 13.484 | 12.869-16.083 | Same Seq Scan and sort, but the filter compares the column directly instead of converting every row to a date | 1007 / 0 | Yes |
| R-7 | Rewrite / route-only index | 2.779 | 2.629-4.501 | Bitmap Index Scan finds R-7's 3,337 rows, but the Bitmap Heap Scan still visits all 1,001 table pages, removes 3,299 rows and sorts | 1011 / 0 | Yes |
| R-7 | Rewrite / chosen index | 0.168 | 0.153-0.173 | Index Scan, no filter and no sort. It stops after 20 entries | 23 / 0 | Yes |
| R-0 | Baseline / primary key only | 39.452 | 36.422-55.520 | Seq Scan, 119,017 rows removed, top-N heapsort | 1007 / 0 | Yes |
| R-0 | Rewrite / primary key only | 29.306 | 23.980-32.274 | Same Seq Scan and top-N heapsort, without the per-row date conversion | 1007 / 0 | Yes |
| R-0 | Rewrite / route-only index | 19.846 | 16.663-70.117 | The planner ignores the index. R-0 is about 75% of the table, so a Seq Scan is cheaper | 1007 / 0 | Yes |
| R-0 | Rewrite / chosen index | 0.186 | 0.162-0.264 | Index Scan, no filter and no sort, stops after 20 of 991 | 24 / 0 | Yes |

Plan files:
- baseline: [R-7](baseline-r7.txt), [R-0](baseline-r0.txt)
- rewrite: [R-7](rewrite-r7.txt), [R-0](rewrite-r0.txt)
- route-only index: [R-7](route-index-r7.txt), [R-0](route-index-r0.txt)
- chosen index: [R-7](chosen-index-r7.txt), [R-0](chosen-index-r0.txt)

`check` passed after every change (4 PASS lines each time).

The timings move with whatever else my machine is doing. R-0's rewrite and route-only rows have the same plan, so the difference in their medians is noise, and the route-only range goes up to 70 ms. That is why I compare the plans and the buffers as well as the times.

**What I predicted before changing anything.** The baseline reads all 1,001 pages, throws away 99.97% of the rows for R-7 and sorts the rest. It can't use an index on the departure because it wraps the column in a date conversion. My prediction: rewriting the date as a range makes an index on the departure usable, and an index in the same order as the `ORDER BY` removes both the filter and the sort, so `LIMIT 20` can stop early. That held.

## Keep or remove?

- **Index sizes:** route-only `trips_route_idx` is **832 kB**, the chosen `trips_route_scheduled_departure_idx` is **4408 kB**. For comparison the primary key is 2640 kB ([indexes-route-only.txt](indexes-route-only.txt), [indexes-chosen.txt](indexes-chosen.txt)).
- **Index to keep:**

  ```sql
  create index trips_route_scheduled_departure_idx on lab08.trips (route_id, scheduled_departure_utc, id)
      where status = 'Scheduled';
  ```

  - `route_id` first, because the query tests it for equality.
  - Then `scheduled_departure_utc, id`, the same order as the `ORDER BY`.
  - Only Scheduled trips, because that is the only status the search wants.
- **One result that supports the decision:** R-0 went from 1007 buffers and a top-N heapsort to 24 buffers and no sort (0.186 ms median). The busy route costs the same as the quiet one, because the scan stops after 20 entries.
- **One alternative rejected, and why:** the route-only index. It helps R-7 a bit (2.8 ms), but R-7 still visits every table page and sorts, because its trips are spread over the whole table. For R-0 the planner doesn't use it at all. I also tested the chosen index without `id` (in a rolled-back transaction, [ai-suggestion-check.txt](ai-suggestion-check.txt)). Then PostgreSQL adds an Incremental Sort on `id`, so `id` stays in the index.
- **What changes when a scheduled departure is inserted, rescheduled or cancelled?**
  - **Insert:** each Scheduled trip adds one entry to the index. A Cancelled one doesn't, because of the `where`.
  - **Reschedule:** the departure is a key column, so the update has to add a new index entry, and the old one stays until vacuum. PostgreSQL can't use its cheaper in-place update (HOT update) for a changed indexed column.
  - **Cancel:** `status` is in the index's `where`, so a cancellation is not a HOT update either. The new row version isn't in the index, and the old entry stays until vacuum removes it.
  - **Route-only index:** departure and status changes don't touch that index at all. So the chosen index is about 5 times bigger and makes every reschedule and cancellation more expensive. I think that is worth it, because a departure search happens far more often than a timetable change. In production I would build it with `create index concurrently`, so it doesn't block writes while it is built.

### AI second opinion

I used **Claude Opus 5.5 (`claude-opus-5-5`)**, run as a separate Claude Code sub-agent that only got the prompt below. It didn't see my index or its measurements.

**My prompt** (the full baseline plan was included, shortened here):

> Answer only from the information in this message. Do not use any tools, do not read files and do not run commands.
>
> I'm optimizing a PostgreSQL 17 query and want a second opinion. Suggest exactly ONE candidate index for this query, with the exact CREATE INDEX statement, and explain in a few sentences why it helps and what it costs on writes. Then say what plan you expect for both routes.
>
> Table (120,008 rows; R-0 has about 75% of the rows, R-1 to R-9 share the rest; about 1 in 13 trips is Cancelled): `create table lab08.trips (id bigint primary key, route_id text not null, scheduled_departure_utc timestamptz not null, status text not null check (status in ('Scheduled', 'Cancelled')));`
>
> Existing indexes: only the primary key, `trips_pkey` on (id).
>
> Query: [candidate.sql, with the UTC range]
>
> Baseline plan for R-7: [the Seq Scan plan from baseline-r7.txt, 60.7 ms, 1007 buffers, 119,970 rows removed]
>
> On 23 October, R-7 has 38 scheduled departures and R-0 has 991. The search returns the first 20.

**What it suggested:** `create index ... on lab08.trips (route_id, scheduled_departure_utc, id) where status = 'Scheduled'`. That is the same index as mine. It predicted:
- an Index Scan with no Sort and no filter for both routes,
- 5-25 buffers and well under 1 ms,
- a size of 4-5 MB,
- that without `id` there would be an Incremental Sort,
- and that R-0 without LIMIT might switch to a Bitmap Heap Scan plus a sort.

**What I checked:**
- **Accepted.** The predictions match the measurements: 23 and 24 buffers, 0.17-0.19 ms and 4408 kB.
- **Incremental Sort:** I tested the version without `id`, and it does get an Incremental Sort.
- **R-0 without a limit:** it does use Bitmap Heap Scan plus Sort, reading 850 buffers in 3.3 ms. That still reads only the pages with R-0 trips that day ([ai-suggestion-check.txt](ai-suggestion-check.txt)).

The AI didn't change my choice, but it gave me two claims to test, and both held.

## Partitioning

From [partition-plans.txt](partition-plans.txt):

| Read | Plain-table plan | Partitions actually accessed | Same result? |
| --- | --- | --- | --- |
| October count | Index Only Scan on `validations_plain_pkey` (validated_utc, id), 198 buffers, 12.3 ms | Only `validations_oct` (Seq Scan, 261 buffers, 13.6 ms). The other months are pruned | Yes, 40,889 in both |
| Ticket 100 history | Seq Scan of all 120,000 rows, 119,988 removed, 765 buffers, 15.1 ms | All three: `validations_sep`, `validations_oct` and `validations_nov` (Append of three Seq Scans, 766 buffers, 11.4 ms) | Yes, 12 in both, `different_ticket_history_rows` = 0 |

**The October report** gets partition pruning: only October is read. But the plain table is just as good here, because its primary key starts with `validated_utc`, so one month is already one range in the index. Partitioning doesn't make this read faster.

**The ticket history** can't be pruned. The ticket id is not the partition key, and support doesn't know the dates, so PostgreSQL has to look in every month. It reads the same number of pages as the plain table. What would help this read is an index on `ticket_id`, in either layout. With partitions that becomes one index per month, and every one of them is searched.

Would I choose monthly partitions?
- **For reporting:** not for speed. The plans show no gain over the plain table's index.
- **For ticket support:** no. It has to read every partition.
- **For monthly retention:** yes, and that is the real reason to do it. Removing September is `drop table lab08.validations_sep` (or `detach partition`), which only changes metadata. On the plain table it is a `delete` of about 39,570 rows, which writes every one of them as a dead row and then needs vacuum. So I would partition by month if the operator needs to remove old months. I would also add an index on `ticket_id`, and keep a date range in reports so they get pruned.
