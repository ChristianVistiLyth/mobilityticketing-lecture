using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Queries;

// Reads a published plan with one SQL statement (the header joined with its rows).
// It only reads the stored copy, never routes or trips.
public static class PublishedPlanQuery
{
    public static async Task<PublishedSnapshot> ExecuteAsync(LectureDbContext db, string planId, CancellationToken ct = default)
    {
        var plan = await db.PublishedPlans
            .AsNoTracking()
            .Where(p => p.Id == planId)
            .Select(p => new
            {
                p.Id,
                p.FromUtc,
                p.ToUtc,
                p.PublishedAtUtc,
                Rows = p.Rows
                    .OrderBy(r => r.Position)
                    .Select(r => new RouteOverviewDto(r.RouteId, r.RouteName, r.ScheduledTripCount, r.NextDepartureUtc))
                    .ToList()
            })
            .SingleOrDefaultAsync(ct);
        if (plan is null) throw new SnapshotNotFoundException(planId);
        return new PublishedSnapshot(plan.Id, new TimeWindow(plan.FromUtc, plan.ToUtc), plan.PublishedAtUtc, plan.Rows);
    }
}
