namespace MobilityTicketing.Lecture07.Data;

// A saved copy of the live board. See 03-read-model.sql.
public class PublishedPlan
{
    public string Id { get; set; } = "";
    public DateTime FromUtc { get; set; }
    public DateTime ToUtc { get; set; }
    public DateTime PublishedAtUtc { get; set; }
    // Virtual because the baseline turns on lazy-loading proxies for the whole model.
    public virtual ICollection<PublishedPlanRow> Rows { get; set; } = new List<PublishedPlanRow>();
}

public class PublishedPlanRow
{
    public string PlanId { get; set; } = "";
    public int Position { get; set; }
    public string RouteId { get; set; } = "";
    public string RouteName { get; set; } = "";
    public int ScheduledTripCount { get; set; }
    public DateTime? NextDepartureUtc { get; set; }
}
