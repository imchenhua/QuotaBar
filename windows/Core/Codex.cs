using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace QuotaBar;

internal sealed record WindowLimit(string Bucket, int Minutes, double Used, DateTimeOffset? Reset)
{
    public double Left => Math.Clamp(100 - Used, 0, 100);
    public string Percent => Left is > 0 and < 1 ? "<1%" : $"{(int)Left}%";
    public string Label(bool en) => Minutes switch
    {
        <= 0 => en ? $"Limit {-Minutes}" : $"窗口{-Minutes}",
        _ when Minutes % 1440 == 0 => Minutes / 1440 + (en ? "d" : "天"),
        _ when Minutes % 60 == 0 => Minutes / 60 + (en ? "h" : "小时"),
        _ => Minutes + (en ? "m" : "分")
    };
    public bool Pending(DateTimeOffset now) => Reset <= now;
    public string Remaining(DateTimeOffset now, bool en) => Pending(now) ? (en ? "Pending" : "待复核") : en ? Percent+" left" : "剩余 "+Percent;
    public string Countdown(DateTimeOffset now, bool en)
    {
        if (Reset is not { } reset) return "—";
        var time = reset - now;
        if (time <= TimeSpan.Zero) return en ? "Pending" : "待刷新";
        if (time.TotalSeconds < 60) return en ? "<1m" : "<1分";
        var m = (long)Math.Ceiling(time.TotalMinutes);
        return (m >= 1440 ? m / 1440 + (en ? "d" : "天") : "") +
               (m / 60 % 24 > 0 ? m / 60 % 24 + (en ? "h" : "时") : "") +
               (m % 60 > 0 ? m % 60 + (en ? "m" : "分") : "");
    }
}

internal sealed record Usage(string Email, string Plan, WindowLimit[] Windows, DateTimeOffset Fetched)
{
    public DateTimeOffset Next(bool battery)
    {
        var next = Fetched.AddMinutes(battery ? 15 : 5);
        foreach (var w in Windows)
            if (w.Reset is { } t && t > Fetched && t < next && t.AddSeconds(2) < next)
                next = t < Fetched.AddSeconds(8) ? Fetched.AddSeconds(10) : t.AddSeconds(2);
        return next;
    }
}

internal enum Problem { Missing, SignedOut, Key, Changed, Limited, Timeout, Invalid }
internal sealed class ProbeException(Problem problem) : Exception { public Problem Kind { get; } = problem; }
internal static class Codex
{
    public static bool IsLocalPath(string path) => Path.IsPathFullyQualified(path) && (!OperatingSystem.IsWindows() ||
        (path.Length >= 3 && char.IsAsciiLetter(path[0]) && path[1] == ':' && (path[2] == '\\' || path[2] == '/')));

    public static string? Locate()
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var app = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var arch = RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "arm64" : "x64";
        var paths = new[] { Path.Combine(home, ".local", "bin"), Path.Combine(home, ".codex", "bin"),
            Path.Combine(local, "Microsoft", "WinGet", "Links"), Path.Combine(app, "npm") }
            .Concat((Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator));
        foreach (var entry in paths.Distinct(StringComparer.OrdinalIgnoreCase))
        {
            var dir = entry.Trim().Trim('"');
            if (!IsLocalPath(dir)) continue;
            var binary = Path.Combine(dir, "codex.exe");
            if (File.Exists(binary)) return binary;
            if (!File.Exists(Path.Combine(dir, "codex.cmd"))) continue;
            var npm = Path.Combine(dir, "node_modules", "@openai", "codex");
            foreach (var variant in new[] { arch, "x64" }.Distinct())
            {
                var triple = (variant == "arm64" ? "aarch64" : "x86_64") + "-pc-windows-msvc";
                foreach (var folder in new[] { npm, Path.Combine(npm,"node_modules","@openai","codex-win32-" + variant) })
                {
                    var exe = Path.Combine(folder, "vendor", triple, "codex", "codex.exe");
                    if (File.Exists(exe)) return exe;
                }
            }
        }
        return null;
    }

    public static ProcessStartInfo Command(string? binary, string home, params string[] args)
    {
        if (binary == null || !IsLocalPath(binary) || !File.Exists(binary)) throw new ProbeException(Problem.Missing);
        if (!IsLocalPath(home)) throw new ProbeException(Problem.Invalid);
        var info = new ProcessStartInfo(binary) { UseShellExecute = false, WorkingDirectory = home };
        info.Environment["CODEX_HOME"] = home;
        foreach (var key in new[] { "OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN" }) info.Environment.Remove(key);
        foreach (var arg in args) info.ArgumentList.Add(arg);
        return info;
    }

    private static async Task<T> Run<T>(ProcessStartInfo info, TimeSpan timeout, CancellationToken token,
        Func<Process, CancellationToken, Task<T>> action)
    {
        info.CreateNoWindow = true;
        info.RedirectStandardInput = info.RedirectStandardOutput = info.RedirectStandardError = true;
        info.StandardInputEncoding = new UTF8Encoding(false);
        info.StandardOutputEncoding = Encoding.UTF8;
        using var limit = CancellationTokenSource.CreateLinkedTokenSource(token);
        limit.CancelAfter(timeout);
        token.ThrowIfCancellationRequested();
        using var child = Process.Start(info) ?? throw new ProbeException(Problem.Missing);
        var err = child.StandardError.BaseStream.CopyToAsync(Stream.Null);
        using var cancel = limit.Token.Register(() => Stop(child));
        try { return await action(child, limit.Token).ConfigureAwait(false); }
        catch (Exception) when (limit.IsCancellationRequested) { throw new ProbeException(Problem.Timeout); }
        finally
        {
            try { child.StandardInput.Close(); } catch (IOException) { }
            if (!child.WaitForExit(350)) Stop(child);
            try { await err.WaitAsync(TimeSpan.FromSeconds(1)).ConfigureAwait(false); } catch (Exception) { }
        }
    }

    private static void Stop(Process child)
    {
        try { if (!child.HasExited) child.Kill(entireProcessTree: true); }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception or NotSupportedException) { }
    }

    public static Task<bool> Login(string? exe, string home, CancellationToken token) =>
        Run(Command(exe, home, "login"), TimeSpan.FromMinutes(10), token, async (child, ct) =>
        {
            await child.StandardOutput.BaseStream.CopyToAsync(Stream.Null, ct);
            await child.WaitForExitAsync(ct);
            return child.ExitCode == 0;
        });

    public static Task<Usage> Read(string? exe, string home, CancellationToken token, bool identityOnly = false) =>
        Run(Command(exe, home, "app-server", "--listen", "stdio://"), TimeSpan.FromSeconds(identityOnly ? 10 : 35), token, async (child, ct) =>
        {
            var buffer = new char[8192];
            int start = 0, end = 0, total = 0;
            async Task<JsonElement> Request(int id, string method, object? parameters = null)
            {
                var request = JsonSerializer.Serialize(new { id, method, @params = parameters });
                await child.StandardInput.WriteLineAsync(request.AsMemory(), ct);
                await child.StandardInput.FlushAsync(ct);
                while (true)
                {
                    var line = new StringBuilder();
                    while (true)
                    {
                        if (start == end)
                        {
                            end = await child.StandardOutput.ReadAsync(buffer.AsMemory(), ct);
                            start = 0;
                            if (end == 0 || (total += end) > 1048576) throw new ProbeException(Problem.Invalid);
                        }
                        var newline = Array.IndexOf(buffer, '\n', start, end - start);
                        line.Append(buffer, start, (newline < 0 ? end : newline) - start);
                        start = newline < 0 ? end : newline + 1;
                        if (newline >= 0) break;
                    }
                    var reply = JsonSerializer.Deserialize<JsonElement>(line.ToString());
                    if (!reply.TryGetProperty("id", out var rid) || rid.ValueKind != JsonValueKind.Number || !rid.TryGetInt32(out var value) || value != id) continue;
                    if (reply.TryGetProperty("error", out var error))
                    {
                        var msg = error.ToString();
                        throw new ProbeException(msg.Contains("429") || msg.Contains("too many requests", StringComparison.OrdinalIgnoreCase) ? Problem.Limited : Problem.Invalid);
                    }
                    return reply.GetProperty("result");
                }
            }
            await Request(1, "initialize", new { clientInfo = new { name = "quotabar", title = "QuotaBar", version = "2.7.0" } });
            await child.StandardInput.WriteLineAsync("{\"method\":\"initialized\",\"params\":{}}");
            async Task<Identity> Account(int id)
            {
                var result = await Request(id, "account/read", new { refreshToken = false });
                var a = result.GetProperty("account");
                if (a.ValueKind == JsonValueKind.Null) throw new ProbeException(Problem.SignedOut);
                if (a.GetProperty("type").GetString() != "chatgpt") throw new ProbeException(Problem.Key);
                string? Get(string name) => a.TryGetProperty(name, out var v) ? v.GetString() : null;
                var email = Get("email");
                if (string.IsNullOrWhiteSpace(email)) throw new ProbeException(Problem.SignedOut);
                return new Identity(email, Get("planType"), Get("id"), Get("accountId"));
            }
            var first = await Account(2);
            if (identityOnly) return new Usage(first.Email, first.Plan ?? "", [], DateTimeOffset.UtcNow);
            var limits = await Request(3, "account/rateLimits/read");
            if (first != await Account(4)) throw new ProbeException(Problem.Changed);
            return Parse(limits, first.Email, first.Plan, DateTimeOffset.UtcNow);
        });

    private sealed record Identity(string Email, string? Plan, string? Id, string? AccountId);

    public static Usage Parse(JsonElement json, string email, string? plan, DateTimeOffset now)
    {
        var windows = new List<WindowLimit>();
        void Append(string key, JsonElement bucket)
        {
            if (bucket.ValueKind != JsonValueKind.Object) return;
            string name = bucket.TryGetProperty("limitName", out var title) && title.GetString() is { Length: > 0 } n ? n : key;
            if (bucket.TryGetProperty("planType", out var p)) plan ??= p.GetString();
            foreach (var slot in new[] { "primary", "secondary" })
            {
                if (!bucket.TryGetProperty(slot, out var w) || w.ValueKind == JsonValueKind.Null) continue;
                var used = w.GetProperty("usedPercent").GetDouble();
                if (!double.IsFinite(used) || used < 0) throw new ProbeException(Problem.Invalid);
                var minutes = w.TryGetProperty("windowDurationMins", out var m) && m.ValueKind == JsonValueKind.Number ? m.GetInt32() : 0;
                DateTimeOffset? reset = null;
                if (w.TryGetProperty("resetsAt", out var r) && r.ValueKind != JsonValueKind.Null)
                {
                    var seconds = r.GetInt64();
                    if (seconds <= 0) throw new ProbeException(Problem.Invalid);
                    reset = DateTimeOffset.FromUnixTimeSeconds(seconds);
                }
                windows.Add(new(name, minutes > 0 ? minutes : slot == "primary" ? -1 : -2, used, reset));
            }
        }
        if (json.TryGetProperty("rateLimitsByLimitId", out var map) && map.ValueKind == JsonValueKind.Object && map.EnumerateObject().Any())
        {
            foreach (var pair in map.EnumerateObject().OrderBy(x => x.Name == "codex" ? 0 : 1).ThenBy(x => x.Name)) Append(pair.Name, pair.Value);
        }
        else if (json.TryGetProperty("rateLimits", out var single)) Append("Codex", single);
        if (windows.Count == 0) throw new ProbeException(Problem.Invalid);
        return new Usage(email, plan ?? "", windows.ToArray(), now);
    }
}
