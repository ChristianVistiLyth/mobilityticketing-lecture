using System.Globalization;

// Builds the Redis key for one journey search. Every input that changes the result is in the key,
// plus a format version, so a new result format never reads an old value.
public static class CacheKey
{
    public const string Version = "v2";

    public static string For(SearchRequest q)
    {
        Validate(q);
        return string.Join(":", "search", "LAB06", Version,
            Part(q.CityId), Part(q.FromStopId), Part(q.ToStopId),
            Instant(q.Start), Instant(q.End));
    }

    // The deliberately incomplete key from section 2. It leaves out the time window.
    public static string Incomplete(SearchRequest q) =>
        $"search:LAB06:{q.CityId}:{q.FromStopId}:{q.ToStopId}";

    public static void Validate(SearchRequest q)
    {
        foreach (var (name, value) in new[] { ("city", q.CityId), ("origin", q.FromStopId), ("destination", q.ToStopId) })
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                throw new ArgumentException($"The {name} id must not be empty.");
            }
        }
        if (q.End <= q.Start)
        {
            throw new ArgumentException("The end time must be after the start time.");
        }
    }

    // Escapes separators such as ':' inside ids, so "A:B" + "C" and "A" + "B:C" give different keys.
    private static string Part(string value) => Uri.EscapeDataString(value);

    // The same instant always gives the same text, whatever offset it was written with.
    private static string Instant(DateTimeOffset value) =>
        value.UtcDateTime.ToString("O", CultureInfo.InvariantCulture);
}
