using Microsoft.EntityFrameworkCore;
using MobilityTicketing.Lecture07.Contracts;
using MobilityTicketing.Lecture07.Data;

namespace MobilityTicketing.Lecture07.Commands;

// Cancelling keeps the trip row and only changes its status. The trip row is locked, so a
// booking of the same trip either sees the trip before the cancellation or after it.
public static class CancelTripCommand
{
    public static async Task<CancelResult> ExecuteAsync(string connection, string tripId, CancellationToken ct = default)
    {
        DatabaseSession.RequireText(tripId, "Trip ID");
        return await DatabaseSession.WriteAsync(connection, $"trip:{tripId}", async db =>
        {
            var trip = await DatabaseSession.LockTripAsync(db, tripId, ct);
            if (trip is null) return CancelResult.NotFound;
            if (trip.Status == "Cancelled") return CancelResult.AlreadyCancelled;
            trip.Status = "Cancelled";
            return CancelResult.Cancelled;
        }, ct);
    }
}

public static class RenameRouteCommand
{
    public static async Task<RenameResult> ExecuteAsync(string connection, string routeId, string name, CancellationToken ct = default)
    {
        DatabaseSession.RequireText(routeId, "Route ID");
        var trimmed = (name ?? "").Trim();
        DatabaseSession.RequireText(trimmed, "Route name");
        return await DatabaseSession.WriteAsync(connection, $"route:{routeId}", async db =>
        {
            var route = await db.Routes.SingleOrDefaultAsync(r => r.Id == routeId, ct);
            if (route is null) return RenameResult.NotFound;
            route.Name = trimmed;
            return RenameResult.Renamed;
        }, ct);
    }
}

// Booking in one transaction: the advisory lock on the request ID makes retries of the same
// request wait for each other, and the row lock on the trip makes booking and cancellation
// see the same current status.
public static class BookTripCommand
{
    public static async Task<BookingResult> ExecuteAsync(string connection, TimeProvider clock, string tripId, string requestId,
        CancellationToken ct = default)
    {
        DatabaseSession.RequireText(tripId, "Trip ID");
        DatabaseSession.RequireText(requestId, "Request ID");
        return await DatabaseSession.WriteAsync(connection, $"booking:{requestId}", async db =>
        {
            // A request that already succeeded gets its original receipt, even if the trip was cancelled later.
            var existing = await db.Bookings.AsNoTracking().SingleOrDefaultAsync(b => b.RequestId == requestId, ct);
            if (existing is not null)
            {
                return existing.TripId == tripId
                    ? new BookingResult(BookingStatus.AlreadyBooked, Receipt(existing))
                    : new BookingResult(BookingStatus.RequestConflict);
            }

            var trip = await DatabaseSession.LockTripAsync(db, tripId, ct);
            if (trip is null) return new BookingResult(BookingStatus.NotFound);
            if (trip.Status != "Scheduled") return new BookingResult(BookingStatus.Cancelled);

            var booking = new Booking
            {
                RequestId = requestId,
                TripId = tripId,
                BookedAtUtc = Precision.ToMicroseconds(clock.GetUtcNow().UtcDateTime)
            };
            db.Bookings.Add(booking);
            return new BookingResult(BookingStatus.Booked, Receipt(booking));
        }, ct);
    }

    private static BookingReceipt Receipt(Booking b) => new(b.RequestId, b.TripId, b.BookedAtUtc);
}

public static class Precision
{
    // PostgreSQL keeps microseconds. Cutting the .NET value to the same precision before saving
    // means the receipt we return equals the one read back on a retry.
    public static DateTime ToMicroseconds(DateTime utc) =>
        new(utc.Ticks - utc.Ticks % TimeSpan.TicksPerMicrosecond, DateTimeKind.Utc);
}
