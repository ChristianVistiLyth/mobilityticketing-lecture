using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;
using MobilityTicketing.Lecture07.Queries;

namespace MobilityTicketing.Lecture07.Commands;

// Publishing copies the live board into published_plans and published_plan_rows in one transaction.
// The advisory lock on the plan ID makes retries wait for each other, so the first one publishes
// and the rest find the stored plan.
public static class PublishPlanCommand
{
    public static async Task<PublishResult> ExecuteAsync(string connection, TimeProvider clock, ApplicationHooks hooks,
        string planId, TimeWindow window, CancellationToken ct = default)
    {
        DatabaseSession.RequireText(planId, "Plan ID");
        window.Validate();
        return await DatabaseSession.WriteAsync(connection, $"publish:{planId}", async db =>
        {
            var existing = await db.PublishedPlans.AsNoTracking()
                .Where(p => p.Id == planId)
                .Select(p => new { p.FromUtc, p.ToUtc })
                .SingleOrDefaultAsync(ct);
            if (existing is not null)
            {
                // Same ID and window is a retry. The original plan stays as it is.
                if (existing.FromUtc == window.FromUtc && existing.ToUtc == window.ToUtc) return PublishResult.AlreadyPublished;
                throw new SnapshotConflictException(planId);
            }

            var rows = await LiveRouteOverviewQuery.ExecuteAsync(db, window, ct);
            db.PublishedPlans.Add(new PublishedPlan
            {
                Id = planId,
                FromUtc = window.FromUtc,
                ToUtc = window.ToUtc,
                PublishedAtUtc = Precision.ToMicroseconds(clock.GetUtcNow().UtcDateTime),
                Rows = rows.Select((r, i) => new PublishedPlanRow
                {
                    PlanId = planId,
                    Position = i + 1,
                    RouteId = r.RouteId,
                    RouteName = r.RouteName,
                    ScheduledTripCount = r.ScheduledTripCount,
                    NextDepartureUtc = r.NextDepartureUtc
                }).ToList()
            });
            return PublishResult.Published;
        }, ct, hooks.BeforePublishCommit);
    }
}
