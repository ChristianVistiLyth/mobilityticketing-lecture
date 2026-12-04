# Lecture 7: Route overview with EF Core

A live departure board, saved dispatch plans and booking, on the teacher's lecture 7 starter. It has its own .NET 8 app and its own PostgreSQL in Docker, so it doesn't use the root `compose.yaml`. The [application contract](docs/contract.md) is the teacher's.

| What | Where |
| --- | --- |
| Design, two designs compared, transaction boundaries | [docs/design.md](docs/design.md) |
| Measurements, check sequence and tests | [docs/evidence/lecture07/README.md](docs/evidence/lecture07/README.md) |
| The six methods | [src/MobilityTicketing.Lecture07/StudentApplication.cs](src/MobilityTicketing.Lecture07/StudentApplication.cs) |
| Queries | [Queries/LiveRouteOverviewQuery.cs](src/MobilityTicketing.Lecture07/Queries/LiveRouteOverviewQuery.cs), [Queries/PublishedPlanQuery.cs](src/MobilityTicketing.Lecture07/Queries/PublishedPlanQuery.cs) |
| Commands | [Commands/TripCommands.cs](src/MobilityTicketing.Lecture07/Commands/TripCommands.cs), [Commands/PublishPlanCommand.cs](src/MobilityTicketing.Lecture07/Commands/PublishPlanCommand.cs) |
| Plan storage | [03-read-model.sql](database/postgres/lecture07/03-read-model.sql), [Data/PublishedPlan.cs](src/MobilityTicketing.Lecture07/Data/PublishedPlan.cs), [Data/LectureDbContext.ReadModels.cs](src/MobilityTicketing.Lecture07/Data/LectureDbContext.ReadModels.cs) |
| My tests | [tests/.../StudentTests.cs](tests/MobilityTicketing.Lecture07.Tests/StudentTests.cs) |

The first commit in [pull request #6](https://github.com/ChristianVistiLyth/mobilityticketing-lecture/pull/6) is the starter as it was, without its GitHub Actions workflow. My changes are the files above, plus `run_demo.sh` and the evidence. I left the rest of the starter alone.

## Run it

You only need Docker Desktop. The project pins .NET SDK 8.0.426, and it builds and runs inside Docker. Run from this folder:

```bash
cd lecture07
docker compose up -d --wait postgres
docker compose build app tests
docker compose run --rm app reset
docker compose run --rm tests --filter Category=Starter
docker compose run --rm tests --filter Category=Acceptance
docker compose run --rm tests --filter Category=Student
sh run_demo.sh
```

- **Rebuild:** after a code or SQL change, run `docker compose build app tests` again.
- **Reset:** `reset` recreates `lab07` with my plan tables, and clears bookings and plans. The tests reset their own database, `mobility_l07_test`.
- **Demo:** `run_demo.sh` runs the check sequence and the measurements at both sizes. It takes about 4 minutes, because every command starts a new container.
- **Stop:** `docker compose stop`.

## In short

- The live board is one SQL statement that projects into `RouteOverviewDto`. 1 read and 0 entities, against the baseline's 201 reads and 100,000 Trip entities on the large fixture.
- A published plan is a copy in `published_plans` and `published_plan_rows`. A rename or cancellation doesn't touch it, and reading it is 1 statement.
- Booking and publication are one transaction each, with an advisory lock on the request or plan ID for retries. Booking and cancellation lock the same trip row.
