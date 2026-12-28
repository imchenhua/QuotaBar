using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace QuotaBar;

internal sealed class Profile
{
    public Guid Id { get; init; }
    public Usage? Usage { get; set; }
    [System.Text.Json.Serialization.JsonIgnore]
    public bool Refreshing { get; set; }
    public bool Available() => !Refreshing && Usage != null;
    public DateTimeOffset Attempt { get; set; }
    public DateTimeOffset Retry { get; set; }
    public Problem? Error { get; set; }
    public int Failures { get; set; }
    public DateTimeOffset Due(DateTimeOffset now, bool battery, bool manual=false)
    {
        if (Attempt > now.AddMinutes(1)) return now;
        var due = manual && Error != Problem.Limited ? now : Error != null ? Retry : Usage?.Next(battery) ?? now;
        var earliest = Attempt.AddSeconds(10);
        return earliest > due ? earliest : due;
    }
    public bool Ready(DateTimeOffset now, bool manual, bool battery) => Due(now,battery,manual) <= now;
    public void Failed(Problem kind, DateTimeOffset now)
    {
        if (kind is Problem.Key or Problem.SignedOut or Problem.Changed) Usage = null;
        Error = kind;
        Failures = Math.Min(5,Failures+1);
        Retry = now.AddMinutes(Math.Min(30, 1 << Failures));
    }
    public void Accept(Usage usage)
    {
        Usage = usage;
        Error = null;
        Failures = 0;
        Retry = default;
    }
}

internal sealed class PinSave
{
    public DateTimeOffset? Deadline { get; private set; }
    public void Changed(DateTimeOffset now) => Deadline=now.AddMilliseconds(300);
    public void Saved() => Deadline=null;
    public bool Take(DateTimeOffset now,bool closing=false)
    {
        if (Deadline is not {} due || (!closing && due>now && due-now<=TimeSpan.FromMilliseconds(300))) return false;
        Deadline=null;
        return true;
    }
}

internal sealed class Preferences
{
    public bool? English { get; set; }
    public bool Pause { get; set; }
    public bool Adaptive { get; set; } = true;
    public bool Prices { get; set; } = true;
    public bool Alerts { get; set; }
    public int Pin { get; set; }
    public string? Executable { get; set; }
    public List<Profile> Profiles { get; set; } = [new()];
    public string RefreshResult(int updated,bool en)
    {
        int total=Profiles.Count;
        if (updated==total) return en ? "Quotas updated" : "额度已更新";
        if (updated==0) return en ? "Update failed" : "额度刷新失败";
        return en ? $"Updated {updated}/{total}" : $"已更新 {updated}/{total} 个账号";
    }
    public Snapshot? Market { get; set; }
    public Dictionary<string, History> History { get; set; } = new();
    public DateTimeOffset LastCheck { get; set; }
    public bool Offline { get; set; }
    public DateTimeOffset MarketDue(DateTimeOffset now, bool backgroundBattery, bool manual=false)
    {
        if (LastCheck == default || LastCheck > now.AddMinutes(1)) return now;
        return LastCheck.AddSeconds(Offline || manual ? 60 : backgroundBattery ? 1800 : 900);
    }
    public string? OriginalUserHome { get; set; }
    public string? OriginalHome { get; set; }
    public Guid Selected { get; set; }
    public bool Confirmed { get; set; }
    public static Preferences Load(string file)
    {
        if (!File.Exists(file)) return new();
        var p = JsonSerializer.Deserialize<Preferences>(File.ReadAllBytes(file)) ?? throw new InvalidDataException();
        if (p.Profiles is not { Count: > 0 } || p.Profiles.Any(x => x == null) || p.Profiles[0].Id != Guid.Empty ||
            p.Profiles.DistinctBy(x => x.Id).Count() != p.Profiles.Count || !p.Profiles.Any(x => x.Id == p.Selected) ||
            p.History == null || p.Market is { Quotes: null } || p.Pin < 0 || p.Pin >= Radar.Plans.Length ||
            p.Profiles.Any(x => x.Usage is {} v && (v.Windows == null || string.IsNullOrWhiteSpace(v.Email) || v.Windows.Any(w => w is null || w.Used < 0)))) throw new InvalidDataException();
        return p;
    }
    public void Save(string file)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        var temp = file + "." + Guid.NewGuid().ToString("N") + ".new";
        using (var stream = new FileStream(temp, FileMode.CreateNew,FileAccess.Write,FileShare.None))
        {
            JsonSerializer.Serialize(stream,this);
            stream.Flush(true);
        }
        File.Move(temp,file,true);
    }
}

internal sealed class Profiles(Preferences data, string root, Func<string?> readUser, Action<string?> writeUser, Action save)
{
    public string Home(Guid id) => id == Guid.Empty ? data.OriginalHome! : Path.Combine(root,"accounts",id.ToString("N"));
    private string? Setting(Guid id) => id == Guid.Empty ? data.OriginalUserHome : Home(id);
    private static bool Same(string? a, string? b) => string.Equals(a,b,StringComparison.OrdinalIgnoreCase);
    public bool Matches => Same(readUser(),Setting(data.Selected));

    public void Initialize(string fallback)
    {
        var current = readUser();
        if (data.OriginalHome == null)
        {
            data.OriginalUserHome = current;
            data.OriginalHome = current ?? fallback;
            save();
        }
        if (Matches) return;
        var found = data.Profiles.Find(x => Same(Setting(x.Id),current));
        if (found != null) data.Selected = found.Id;
        else
        {
            data.Selected = Guid.Empty;
            data.OriginalUserHome = current;
            data.OriginalHome = current ?? fallback;
            data.Profiles[0] = new();
        }
        save();
    }

    // 仅在用户主动切换时修改当前用户的 CODEX_HOME，不处理令牌和登录文件。
    public async Task Switch(Profile target, Func<string,Task<Usage>> verify)
    {
        if (!data.Profiles.Contains(target) || target.Id == data.Selected || target.Refreshing || target.Usage == null || !Matches) throw new InvalidOperationException();
        var original = data.Selected;
        var email = target.Usage.Email;
        var actual = await verify(Home(target.Id));
        if (actual.Email != email || !Matches || original != data.Selected || !data.Profiles.Contains(target) || target.Refreshing || target.Usage?.Email != email) throw new InvalidOperationException();
        Select(target.Id);
    }

    public void Restore()
    {
        if (!Matches) throw new InvalidOperationException();
        Select(Guid.Empty);
    }

    private void Select(Guid id)
    {
        var original = data.Selected;
        var next = Setting(id);
        try
        {
            writeUser(next);
            if (!Same(readUser(),next)) throw new InvalidOperationException();
            data.Selected = id;
            save();
        }
        catch
        {
            data.Selected = original;
            if (Same(readUser(),next)) writeUser(Setting(original));
            throw;
        }
    }
}
