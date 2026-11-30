using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using Xunit;

namespace MobilityTicketing.Lecture07.Tests;

[Trait("Category", "Student")]
public class StudentTests : Fixture
{
    // The check sequence from the lab: a new plan records the changes, the old plan doesn't.
    [Fact]
    public async Task A_revised_plan_records_the_changes_and_the_morning_plan_keeps_the_old_values()
    {
        await App.PublishSnapshotAsync("morning", TimeWindow.Morning);
        await App.CancelTripAsync("T102");
        await App.RenameRouteAsync("R1", "City Ring");
        Clock.Now = Clock.Now.AddMinutes(5);
        await App.PublishSnapshotAsync("revised", TimeWindow.Morning);

        var morning = await App.ReadSnapshotAsync("morning");
        var revised = await App.ReadSnapshotAsync("revised");
        Assert.Equal(new RouteOverviewDto("R1", "City Loop", 2, Utc(6, 0)), morning.Routes[0]);
        Assert.Equal(new RouteOverviewDto("R1", "City Ring", 1, Utc(6, 20)), revised.Routes[0]);
        Assert.True(revised.PublishedAtUtc > morning.PublishedAtUtc);
    }

    // Concurrency: two different plans published at the same time must not mix windows or rows.
    [Fact]
    public async Task Two_different_plans_published_at_the_same_time_keep_their_own_window_and_rows()
    {
        var later = new TimeWindow(Utc(7, 0), Utc(8, 0));
        var results = await Task.WhenAll(
            App.PublishSnapshotAsync("morning", TimeWindow.Morning),
            App.PublishSnapshotAsync("later", later));
        Assert.All(results, r => Assert.Equal(PublishResult.Published, r));

        var morning = await App.ReadSnapshotAsync("morning");
        var saved = await App.ReadSnapshotAsync("later");
        Assert.Equal(TimeWindow.Morning, morning.Window);
        AssertRows(Baseline, morning.Routes);
        Assert.Equal(later, saved.Window);
        AssertRows(await App.ReadOverviewAsync(later), saved.Routes);
    }

    // Failure: a publication that fails before commit must not block a later retry with the same ID,
    // and the retry captures the values that are current at that point.
    [Fact]
    public async Task A_failed_publication_can_be_retried_with_the_same_ID()
    {
        var failing = new StudentApplication(Connection, Clock, new ApplicationHooks
        {
            BeforePublishCommit = () => throw new InvalidOperationException("crash before commit")
        });
        await Assert.ThrowsAsync<InvalidOperationException>(() => failing.PublishSnapshotAsync("dispatch", TimeWindow.Morning));
        await App.CancelTripAsync("T102");

        Assert.Equal(PublishResult.Published, await App.PublishSnapshotAsync("dispatch", TimeWindow.Morning));
        var saved = await App.ReadSnapshotAsync("dispatch");
        Assert.Equal(1, saved.Routes[0].ScheduledTripCount);
        await using var db = Db();
        Assert.Equal(1, await db.PublishedPlans.CountAsync());
    }

    // Concurrency: many cancellations of the same trip give exactly one Cancelled, and the row stays.
    [Fact]
    public async Task Parallel_cancellations_of_one_trip_report_one_cancellation()
    {
        var results = await Task.WhenAll(Enumerable.Range(0, 8).Select(_ => App.CancelTripAsync("T103")));
        Assert.Equal(1, results.Count(r => r == CancelResult.Cancelled));
        Assert.Equal(7, results.Count(r => r == CancelResult.AlreadyCancelled));
        await using var db = Db();
        Assert.Equal(9, await db.Trips.CountAsync());
    }

    // Rename trims the name. A name that is only spaces after trimming is rejected and changes nothing.
    [Fact]
    public async Task Rename_trims_the_name_and_rejects_a_name_of_only_spaces()
    {
        Assert.Equal(RenameResult.Renamed, await App.RenameRouteAsync("R2", "  Campus Express  "));
        Assert.Equal("Campus Express", (await App.ReadOverviewAsync(TimeWindow.Morning))[1].RouteName);

        var before = await State();
        await Assert.ThrowsAsync<ArgumentException>(() => App.RenameRouteAsync("R2", "   "));
        Assert.Equal(before, await State());
    }
}
