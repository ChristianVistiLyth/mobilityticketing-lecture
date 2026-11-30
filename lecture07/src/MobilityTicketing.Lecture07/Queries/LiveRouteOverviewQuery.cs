using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Queries;

// The live board as one SQL statement. It projects straight to RouteOverviewDto, so no Route or
// Trip entities are loaded. Count and next departure are computed in the database per route
// with the trips_route_window index, and routes without departures come back as 0 / null.
public static class LiveRouteOverviewQuery
{
    public static Task<List<RouteOverviewDto>> ExecuteAsync(LectureDbContext db, TimeWindow window, CancellationToken ct = default)
    {
        var from = window.FromUtc;
        var to = window.ToUtc;
        return db.Routes
            .AsNoTracking()
            .OrderBy(r => r.Id)
            .Select(r => new RouteOverviewDto(
                r.Id,
                r.Name,
                r.Trips.Count(t => t.Status == "Scheduled" && t.DepartureUtc >= from && t.DepartureUtc < to),
                r.Trips
                    .Where(t => t.Status == "Scheduled" && t.DepartureUtc >= from && t.DepartureUtc < to)
                    .Min(t => (DateTime?)t.DepartureUtc)))
            .ToListAsync(ct);
    }
}
