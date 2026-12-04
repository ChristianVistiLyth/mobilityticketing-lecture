using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using StackExchange.Redis;

// dotnet run --project lecture06/CacheLab -- <command> [--ttl seconds] [--delay ms]
//
//   morning | evening                 cached search, CPH Norreport to Airport on 2026-10-02, 06-07 or 18-19 UTC
//   search FROM TO START END          cached search for any stop pair in CPH, START and END with Z or an offset
//   uncached morning|evening          MongoDB only, no Redis
//   key morning|evening               print the cache key only
//   incomplete-key                    section 2: the key without the time window
//   keys                              section 2: checks of the key function
//   concurrent                        section 7: two batches of ten parallel morning searches
//
// Exit codes: 0 ok, 1 search error, 2 bad input.

var args_ = args.ToList();
var ttl = TimeSpan.FromSeconds(ReadOption("--ttl", 20, min: 1));
var delay = ReadOption("--delay", 0, min: 0);
var command = args_.FirstOrDefault() ?? "morning";

var morning = Request("STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z");
var evening = Request("STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T18:00:00Z", "2026-10-02T19:00:00Z");
SearchRequest Named(string name) => name == "evening" ? evening : morning;

try
{
    switch (command)
    {
        case "keys":
            return CheckKeys();
        case "key":
            Console.WriteLine(CacheKey.For(Named(args_.ElementAtOrDefault(1) ?? "morning")));
            return 0;
        case "uncached":
            return await Uncached(Named(args_.ElementAtOrDefault(1) ?? "morning"));
        case "incomplete-key":
            return await IncompleteKey();
        case "concurrent":
            return await Concurrent();
        case "search":
            if (args_.Count < 5) return Usage();
            return await Cached(Request(args_[1], args_[2], args_[3], args_[4]));
        case "morning":
        case "evening":
            return await Cached(Named(command));
        default:
            return Usage();
    }
}
catch (ArgumentException e)
{
    Console.WriteLine($"invalid search: {e.Message}");
    return 2;
}

// One cached search, with everything the lab asks to record.
async Task<int> Cached(SearchRequest request)
{
    var total = Stopwatch.StartNew();
    using var redis = await ConnectRedis();
    var mongo = new MongoJourneySearch { DelayMilliseconds = delay };
    var cached = new CachedJourneySearch(redis.GetDatabase(), mongo, ttl, message => Console.WriteLine($"cache: {message}"));
    var search = Stopwatch.StartNew();
    try
    {
        var outcome = await cached.Search(request);
        Console.WriteLine($"key: {outcome.Key}");
        Console.WriteLine($"source: {(outcome.Source == "hit" ? "Redis" : "MongoDB")} ({outcome.Source})");
        Console.WriteLine($"trips: {TripIds(outcome.Items)}");
        Console.WriteLine($"MongoDB calls: {mongo.Calls}");
        Console.WriteLine($"elapsed: search {search.ElapsedMilliseconds} ms, total with connect {total.ElapsedMilliseconds} ms");
        return 0;
    }
    catch (Exception e) when (e is not ArgumentException)
    {
        // No usable cached result and MongoDB failed. Say so instead of returning [].
        Console.WriteLine($"search error: {e.GetType().Name}: {FirstLine(e.Message)}");
        Console.WriteLine($"MongoDB calls: {mongo.Calls}");
        Console.WriteLine($"elapsed: search {search.ElapsedMilliseconds} ms, total with connect {total.ElapsedMilliseconds} ms");
        return 1;
    }
}

async Task<int> Uncached(SearchRequest request)
{
    var mongo = new MongoJourneySearch();
    var items = await mongo.Fetch(request);
    Console.WriteLine($"uncached trips: {TripIds(items)}");
    Console.WriteLine($"MongoDB calls: {mongo.Calls}");
    return 0;
}

// Section 2: stores the morning result under a key without the time window, then reads it back
// for the evening search.
async Task<int> IncompleteKey()
{
    using var redis = await ConnectRedis();
    var cache = redis.GetDatabase();
    var mongo = new MongoJourneySearch();
    var key = CacheKey.Incomplete(morning);

    var morningItems = await mongo.Fetch(morning);
    var json = JsonSerializer.Serialize(new CachedSearch(CachedJourneySearch.SchemaVersion, DateTimeOffset.UtcNow, morningItems),
        new JsonSerializerOptions(JsonSerializerDefaults.Web));
    await cache.StringSetAsync(key, json, TimeSpan.FromMinutes(5));
    Console.WriteLine($"incomplete key: {key}");
    Console.WriteLine($"morning 06-07, stored under it: {TripIds(morningItems)}");

    var eveningItems = await mongo.Fetch(evening);
    Console.WriteLine($"evening 18-19, uncached search: {TripIds(eveningItems)}");

    CachedJourneySearch.TryRead((await cache.StringGetAsync(CacheKey.Incomplete(evening))).ToString(), out var fromRedis);
    Console.WriteLine($"evening 18-19, read from the same key: {TripIds(fromRedis)}");
    await cache.KeyDeleteAsync(key);
    return 0;
}

// Section 2: the four checks of the key function.
int CheckKeys()
{
    var checks = new (string Name, bool Passed)[]
    {
        ("morning and evening give different keys", CacheKey.For(morning) != CacheKey.For(evening)),
        ("origin and destination reversed give different keys",
            CacheKey.For(morning) != CacheKey.For(Request("STOP-AIRPORT", "STOP-NORREPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"))),
        ("06:00Z and 08:00+02:00 give the same key",
            CacheKey.For(morning) == CacheKey.For(Request("STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T08:00:00+02:00", "2026-10-02T09:00:00+02:00"))),
        ("stop pairs A:B / C and A / B:C give different keys",
            CacheKey.For(Request("A:B", "C", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"))
            != CacheKey.For(Request("A", "B:C", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"))),
        ("ids keep their case", CacheKey.For(morning) != CacheKey.For(Request("stop-norreport", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"))),
        ("an empty id is rejected", Throws(() => CacheKey.For(Request("", "STOP-AIRPORT", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z")))),
        ("an end that is not after the start is rejected", Throws(() => CacheKey.For(Request("STOP-NORREPORT", "STOP-AIRPORT", "2026-10-02T07:00:00Z", "2026-10-02T07:00:00Z")))),
    };
    Console.WriteLine($"morning key: {CacheKey.For(morning)}");
    Console.WriteLine($"evening key: {CacheKey.For(evening)}");
    Console.WriteLine($"A:B / C key: {CacheKey.For(Request("A:B", "C", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"))}");
    Console.WriteLine($"A / B:C key: {CacheKey.For(Request("A", "B:C", "2026-10-02T06:00:00Z", "2026-10-02T07:00:00Z"))}");
    foreach (var (name, passed) in checks)
    {
        Console.WriteLine($"{(passed ? "PASS" : "FAIL")}  {name}");
    }
    return checks.All(c => c.Passed) ? 0 : 1;
}

// Section 7: ten parallel requests for the same search, twice. The first batch starts with no cached value.
async Task<int> Concurrent()
{
    using var redis = await ConnectRedis();
    var cache = redis.GetDatabase();
    var mongo = new MongoJourneySearch { DelayMilliseconds = delay };
    var cached = new CachedJourneySearch(cache, mongo, ttl, _ => { });
    await cache.KeyDeleteAsync(CacheKey.For(morning));

    for (var batch = 1; batch <= 2; batch++)
    {
        var before = mongo.Calls;
        var outcomes = await Task.WhenAll(Enumerable.Range(0, 10).Select(_ => cached.Search(morning)));
        var sources = string.Join(", ", outcomes.GroupBy(o => o.Source).Select(g => $"{g.Count()} {g.Key}"));
        Console.WriteLine($"batch {batch}: {sources}, MongoDB calls {mongo.Calls - before}");
    }
    return 0;
}

async Task<ConnectionMultiplexer> ConnectRedis()
{
    var options = ConfigurationOptions.Parse("127.0.0.1:6379");
    options.AbortOnConnectFail = false;
    options.ConnectTimeout = 500;
    options.AsyncTimeout = 500;
    options.ConnectRetry = 1;
    // By default the client queues commands while it is disconnected and waits for a reconnect.
    // With Redis down that cost about 6 seconds per search, even with 500 ms timeouts.
    // FailFast throws at once, so the search goes straight to MongoDB.
    // LAB06_DEFAULT_BACKLOG=1 keeps the default, to measure the difference.
    if (Environment.GetEnvironmentVariable("LAB06_DEFAULT_BACKLOG") != "1")
    {
        options.BacklogPolicy = BacklogPolicy.FailFast;
    }
    return await ConnectionMultiplexer.ConnectAsync(options);
}

SearchRequest Request(string from, string to, string start, string end) =>
    new("CPH", from, to, ParseTime(start), ParseTime(end));

// A time must have Z or an offset. Without one, .NET reads it as this computer's local time,
// and the search would quietly use another window than the one typed.
static DateTimeOffset ParseTime(string text)
{
    if (!Regex.IsMatch(text, @"(Z|[+-]\d\d:\d\d)$", RegexOptions.IgnoreCase)
        || !DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.None, out var value))
    {
        throw new ArgumentException($"'{text}' must be a time with Z or an offset, for example 2026-10-02T06:00:00Z.");
    }
    return value;
}

static string TripIds(List<Journey> items) => JsonSerializer.Serialize(items.Select(i => i.TripId));

static bool Throws(Action action)
{
    try
    {
        action();
        return false;
    }
    catch (ArgumentException)
    {
        return true;
    }
}

// The driver's timeout message is very long. The first sentence says enough.
static string FirstLine(string text)
{
    var line = text.Split('\n')[0].Trim();
    var end = line.IndexOf(". ", StringComparison.Ordinal);
    return end > 0 ? line[..(end + 1)] : line;
}

// Redis rejects an expiry of 0, so --ttl must be at least 1 second.
int ReadOption(string name, int fallback, int min)
{
    var index = args_.IndexOf(name);
    if (index < 0 || index + 1 >= args_.Count) return fallback;
    if (!int.TryParse(args_[index + 1], NumberStyles.Integer, CultureInfo.InvariantCulture, out var value) || value < min)
    {
        Console.WriteLine($"invalid option: {name} needs a whole number of at least {min}");
        Environment.Exit(2);
    }
    args_.RemoveRange(index, 2);
    return value;
}

int Usage()
{
    Console.WriteLine("usage: morning | evening | search FROM TO START END | uncached morning|evening | key morning|evening | incomplete-key | keys | concurrent  [--ttl seconds] [--delay ms]");
    return 2;
}
