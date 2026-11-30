using System.Text.Json;
using StackExchange.Redis;

// Source is where the result came from: hit, miss, invalid or cache unavailable.
public record SearchOutcome(string Key, string Source, List<Journey> Items);

// The value stored in Redis.
public record CachedSearch(int SchemaVersion, DateTimeOffset CachedAtUtc, List<Journey> Items);

// Cache-aside around the MongoDB search: look in Redis first, and on a miss ask MongoDB and save the result.
public sealed class CachedJourneySearch
{
    public const int SchemaVersion = 2;

    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);

    private readonly IDatabase cache;
    private readonly MongoJourneySearch mongo;
    private readonly TimeSpan expiry;
    private readonly Action<string> log;

    public CachedJourneySearch(IDatabase cache, MongoJourneySearch mongo, TimeSpan expiry, Action<string> log)
    {
        this.cache = cache;
        this.mongo = mongo;
        this.expiry = expiry;
        this.log = log;
    }

    public async Task<SearchOutcome> Search(SearchRequest request)
    {
        // Bad input is rejected before Redis or MongoDB is touched.
        var key = CacheKey.For(request);

        string source;
        try
        {
            var value = await cache.StringGetAsync(key);
            if (value.HasValue && TryRead(value.ToString(), out var cached))
            {
                log("hit");
                return new SearchOutcome(key, "hit", cached);
            }
            source = value.HasValue ? "invalid" : "miss";
            log(source);
        }
        catch (Exception e) when (e is RedisException or TimeoutException)
        {
            source = "cache unavailable";
            log($"cache unavailable ({e.GetType().Name})");
        }

        // A MongoDB failure is not caught here. The caller reports it as a search error.
        var items = await mongo.Fetch(request);

        // When the read just failed, don't wait for another Redis timeout on the write.
        if (source != "cache unavailable")
        {
            try
            {
                var json = JsonSerializer.Serialize(new CachedSearch(SchemaVersion, DateTimeOffset.UtcNow, items), Json);
                // Value and expiry in one command, so a value is never stored without its expiry.
                await cache.StringSetAsync(key, json, expiry);
            }
            catch (Exception e) when (e is RedisException or TimeoutException)
            {
                log($"cache write failed ({e.GetType().Name}), returning the MongoDB result");
            }
        }
        return new SearchOutcome(key, source, items);
    }

    // A cached value is only used if it is readable JSON with the right schema version,
    // a timestamp and a list of complete journeys. Anything else counts as a miss.
    public static bool TryRead(string value, out List<Journey> items)
    {
        items = [];
        try
        {
            var cached = JsonSerializer.Deserialize<CachedSearch>(value, Json);
            if (cached is null
                || cached.SchemaVersion != SchemaVersion
                || cached.CachedAtUtc == default
                || cached.Items is null
                || cached.Items.Any(i => i is null))
            {
                return false;
            }
            items = cached.Items;
            return true;
        }
        catch (JsonException)
        {
            return false;
        }
    }
}
