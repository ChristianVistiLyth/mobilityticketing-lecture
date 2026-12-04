# Lecture 9: The last seat

Two passengers try to book the last seat at the same time. The teacher's lecture 9 starter is PostgreSQL 17 in Docker with its own compose file. I wrote the booking function, a variant for every approach in the lab, and a script that runs the two-session experiments.

| What | File |
| --- | --- |
| Every experiment, waits, errors and results, plus the AI review | [docs/evidence.md](docs/evidence.md) |
| Full transcript of the experiments | [docs/experiments.txt](docs/experiments.txt) |
| Final booking function | [sql/book.sql](sql/book.sql) |
| One file per approach, including the ones I didn't choose | [sql/variants/](sql/variants/) |
| The two-session script | [experiments/sessions.sh](experiments/sessions.sh), [experiments/run_all.sh](experiments/run_all.sh) |
| Supplied checks, passing | [docs/check.txt](docs/check.txt) |

The first commit in [pull request #10](https://github.com/ChristianVistiLyth/mobilityticketing-lecture/pull/10) is the starter as it was. I changed `sql/book.sql` and `docs/evidence.md` and replaced this README. The variants, `experiments/` and the output files are new. `database/setup.sql`, `run.sh` and the supplied SQL scripts are unchanged.

## Run it

You need Docker Desktop. In Git Bash on Windows, run `export MSYS_NO_PATHCONV=1` first, otherwise `/lab/...` turns into a Windows path.

```bash
cd lecture09
docker compose up -d --wait postgres
docker compose exec -T postgres bash /lab/run.sh reset
docker compose exec -T postgres bash /lab/run.sh check
docker compose exec -T postgres bash /lab/experiments/run_all.sh
```

`run_all.sh` takes about 15 seconds and ends with a fresh fixture. To try a race by hand, open two terminals with the starter's command and follow any experiment in `docs/experiments.txt`:

```bash
docker compose exec postgres psql -X -U mobility -d mobility_l09 -v ON_ERROR_STOP=1 -v VERBOSITY=verbose
```

To load one of the variants instead of the final function, and to go back to `sql/book.sql` afterwards:

```bash
docker compose exec -T postgres psql -X -U mobility -d mobility_l09 -f /lab/sql/variants/02-conditional.sql
docker compose exec -T postgres bash /lab/run.sh load
```

## In short

- **Read, decide, write lets both passengers through.** At READ COMMITTED it gave 2 bookings and a counter of 1, and BEGIN/COMMIT and the CHECK didn't stop it.
- **The final function lets the database decide.** It uses one conditional `UPDATE ... WHERE reserved_seats < capacity`. The second passenger waits for the first and then gets "full", and a rollback gives the seat back.
- **Retries are safe.** A unique request ID plus a savepoint means a retried request gets its original booking. The AI review found a case where it didn't: a concurrent retry of the request that took the last seat. My test confirmed it and the fix works.
- **I didn't choose the other approaches:**
  - table lock, because it blocks other trips,
  - advisory lock, because it is a separate step that every booking path has to remember before it reads. The conditional update has the check inside the write itself,
  - optimistic check, because it fails even when a seat is free.
