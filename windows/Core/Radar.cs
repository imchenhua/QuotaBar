using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace QuotaBar;

internal sealed record Quote(int Count, decimal? Price, decimal? Warranty, DateTimeOffset At)
{
    public bool Fresh(DateTimeOffset now) => At >= now.AddHours(-2) && At <= now.AddMinutes(5);
}
internal sealed record Snapshot(string Id, DateTimeOffset At, bool Stale, Dictionary<string, Quote> Quotes);
internal sealed record History(DateTimeOffset At, decimal Last, decimal Low, DateTimeOffset? Sent);

internal static class Radar
{
    public const string Index = "https://data.priceai.cc/latest.json";
    public static readonly string[] Plans = ["chatgpt-plus-recharge", "chatgpt-pro-5x", "chatgpt-pro-20x", "chatgpt-pro-500"];
    public static string Name(int index, bool en) => index == 0 ? (en ? "Plus recharge" : "Plus 正价代充") : new[] { "", "Pro $100", "Pro $200", "Pro $500" }[index];
    private static readonly HttpClient Http = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, AutomaticDecompression = DecompressionMethods.All }) { Timeout = TimeSpan.FromSeconds(18) };
    private static async Task<byte[]> Download(string url, CancellationToken ct)
    {
        using var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.UserAgent.ParseAdd("QuotaBar/2.7.0 (Windows)");
        req.Headers.Accept.ParseAdd("application/json");
        using var response = await Http.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
        var max = url == Index ? 8192 : 3000000;
        if (response.StatusCode != HttpStatusCode.OK || response.Content.Headers.ContentType?.MediaType != "application/json" || response.Content.Headers.ContentLength > max) throw new InvalidDataException();
        await response.Content.LoadIntoBufferAsync(max,ct);
        return await response.Content.ReadAsByteArrayAsync(ct);
    }

    public static bool SamePrices(Snapshot? previous, Snapshot next)
    {
        if (previous==null || previous.Stale!=next.Stale || previous.Quotes.Count!=next.Quotes.Count) return false;
        foreach (var (plan,q) in next.Quotes)
        {
            if (!previous.Quotes.TryGetValue(plan,out var old) || old.Price!=q.Price ||
                old.Warranty!=q.Warranty || (old.Count==0)!=(q.Count==0)) return false;
        }
        return true;
    }

    private static decimal? Cny(JsonElement offer)
    {
        if (offer.ValueKind != JsonValueKind.Object || offer.GetProperty("currency").GetString() != "CNY" ||
            offer.GetProperty("status").GetString() is not ("in_stock" or "low_stock") ||
            (offer.TryGetProperty("effective_status", out var status) && status.GetString() is not (null or "available"))) return null;
        var p = offer.GetProperty("price").GetDecimal();
        return p is >= 0.01m and <= 1000000m ? p : null;
    }

    public static async Task<Snapshot> Read(Snapshot? previous, DateTimeOffset now, CancellationToken token,
        Func<string,CancellationToken,Task<byte[]>>? get = null)
    {
        get ??= Download;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromSeconds(30));
        var index = JsonSerializer.Deserialize<JsonElement>(await get(Index, timeout.Token));
        var id = index.GetProperty("snapshot_id").GetString() ?? "";
        var stamp = index.GetProperty("generated_at").GetDateTimeOffset();
        var stale = index.GetProperty("stale").GetBoolean();
        const string schema = "price-radar.v1";
        var url = $"https://data.priceai.cc/v1/snapshots/{id}.json";
        if (index.GetProperty("schema_version").GetString() != schema || !Regex.IsMatch(id,@"\A[A-Za-z0-9_-]{10,100}\z") ||
            index.GetProperty("snapshot_url").GetString() != url || stamp > now.AddMinutes(5) || stamp < previous?.At) throw new InvalidDataException();
        if (previous?.Id == id)
        {
            if (stamp != previous.At) throw new InvalidDataException();
            return previous with { Stale = previous.Stale || stale };
        }
        var feed = JsonSerializer.Deserialize<JsonElement>(await get(url, timeout.Token));
        if (feed.GetProperty("schema_version").GetString() != schema || feed.GetProperty("snapshot_id").GetString() != id ||
            feed.GetProperty("generated_at").GetDateTimeOffset() != stamp || feed.GetProperty("stale").GetBoolean() != stale) throw new InvalidDataException();
        var quotes = new Dictionary<string, Quote>();
        foreach (var row in feed.GetProperty("products").EnumerateArray())
        {
            var key = row.GetProperty("id").GetString();
            if (key == null || !Plans.Contains(key) || row.GetProperty("slug").GetString() != key || row.GetProperty("platform").GetString() != "ChatGPT") continue;
            var at = row.GetProperty("snapshot_generated_at").GetDateTimeOffset();
            int count = row.GetProperty("in_stock_count").GetInt32();
            if (at > now.AddMinutes(5) || count < 0 || quotes.ContainsKey(key)) throw new InvalidDataException();
            if (previous?.Quotes.GetValueOrDefault(key) is { } last && last.At > at) { quotes.Add(key,last); continue; }
            var price = count > 0 && row.TryGetProperty("lowest_offer", out var offer) ? Cny(offer) : null;
            if (price != null && (!row.TryGetProperty("lowest_price", out var p) || p.ValueKind != JsonValueKind.Number || price != p.GetDecimal())) price = null;
            decimal? warranty = null;
            if (price != null && row.TryGetProperty("presets",out var presets))
                foreach (var preset in presets.EnumerateArray())
                    if (preset.GetProperty("label").GetString() == "质保" && (at-preset.GetProperty("generated_at").GetDateTimeOffset()).Duration().TotalHours <= 2)
                        warranty = preset.GetProperty("top_offers").EnumerateArray().Select(Cny).Min();
            quotes.Add(key,new(count,price,warranty,at));
        }
        if (quotes.Count == 0) throw new InvalidDataException();
        return new(id,stamp,stale,quotes);
    }

    public static decimal? Record(Snapshot data, Dictionary<string,History> history, string? notify, DateTimeOffset now)
    {
        if (data.Stale) return null;
        decimal? alert = null;
        foreach (var (id,q) in data.Quotes)
        {
            if (!q.Fresh(now) || q.Price is not decimal price || q.Count <= 0) continue;
            var old = history.GetValueOrDefault(id);
            if (old != null && q.At <= old.At) continue;
            var sent = old?.Sent;
            if (id == notify && old != null && price < old.Low && (sent == null || now - sent >= TimeSpan.FromHours(6)))
            { alert = price; sent = now; }
            history[id] = new(q.At,price,Math.Min(price,old?.Low ?? price),sent);
        }
        return alert;
    }
}
