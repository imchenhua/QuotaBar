using System.Diagnostics;
using System.Text.Json;
using QuotaBar;

static void Check(bool good, string check)
{
    if (!good) throw new Exception(check);
}
static async Task Reject<T>(Func<Task> run) where T:Exception
{
    try { await run(); } catch (T) { return; }
    throw new Exception("应拒绝但完成了操作");
}
var now = DateTimeOffset.UtcNow;
if (args.Contains("--live"))
{
    var live = await Radar.Read(null, now, CancellationToken.None);
    Check(live.Quotes.Count==4,"未取全四档");
    foreach (var (id,q) in live.Quotes) Console.WriteLine($"{id} {q.Price} 元 {q.Count} 条 {q.At:u}");
    return;
}
var temp = Directory.CreateTempSubdirectory("qb-test-").FullName;
try
{
    var multi = JsonSerializer.Deserialize<JsonElement>("""{"rateLimitsByLimitId":{"spark":{"primary":{"usedPercent":99.5,"windowDurationMins":300}},"codex":{"primary":{"usedPercent":63,"windowDurationMins":10080,"resetsAt":1800000000}}}}""");
    var view = Codex.Parse(multi,"alpha@example.invalid","plus",DateTimeOffset.FromUnixTimeSeconds(1799999980));
    Check(view.Windows.Length==2 && view.Windows[0].Percent=="37%" && view.Windows[0].Label(false)=="7天" && view.Windows[1].Percent=="<1%" && view.Windows[1].Countdown(now,true)=="—","多窗口与空值");
    Check(view.Next(true)==view.Fetched.AddSeconds(22) && view.Windows[0].Countdown(view.Fetched.AddSeconds(21),false)=="待刷新","重置复核");
    var reset=view.Windows[0].Reset!.Value;
    Check(view.Windows[0].Remaining(reset.AddTicks(-1),false)=="剩余 37%" && view.Windows[0].Remaining(reset,false)=="待复核" && view.Windows[0].Remaining(reset.AddHours(1),true)=="Pending" && !view.Windows[1].Pending(reset),"重置边界不展示上个周期的百分比");
    var throttle=new Profile { Attempt=now };
    Check(!throttle.Ready(now.AddSeconds(9.999),true,false) && throttle.Ready(now.AddSeconds(10),true,false),"手动刷新冷却边界");
    throttle.Accept(view with {Fetched=now,Windows=[]});
    Check(throttle.Due(now,false)==now.AddMinutes(5) && throttle.Due(now,true)==now.AddMinutes(15),"正常与电池刷新时间");
    throttle.Failed(Problem.Limited,now);
    Check(throttle.Due(now,false,true)==now.AddMinutes(2) && !throttle.Ready(now.AddSeconds(119),true,true) && throttle.Ready(now.AddSeconds(120),true,true),"限流不会被手动刷新绕过");
    var clockBack=now.AddHours(-2);
    Check(throttle.Due(clockBack,false)==clockBack && throttle.Ready(clockBack,false,true),"时钟回拨后恢复调度");
    var market=new Preferences {LastCheck=now};
    Check(market.MarketDue(now,false)==now.AddMinutes(15) && market.MarketDue(now,true)==now.AddMinutes(30) && market.MarketDue(now,true,true)==now.AddSeconds(60),"比价省电调度");
    market.Offline=true;
    for(int i=0;i<60;i++) Check(market.MarketDue(now.AddSeconds(i),true,i%2==0)==now.AddSeconds(60),"重复操作不得推迟失败重试");
    Check(market.MarketDue(clockBack,false)==clockBack,"回拨后报价重查");
    Console.WriteLine("通过：待复核、冷却边界、省电调度、时钟回拨及连续 60 次重试");
    var pinSave=new PinSave();
    var pinPrefs=new Preferences();
    var pinPath=Path.Combine(temp,"pin.json");
    int writes=0;
    void Persist(DateTimeOffset time,bool closing=false)
    {
        if (!pinSave.Take(time,closing)) return;
        pinPrefs.Save(pinPath);writes++;
    }
    for(int i=0;i<100;i++)
    {
        var at=now.AddMilliseconds(i*40);
        pinPrefs.Pin=(i+2)%4;
        pinSave.Changed(at);
        Persist(at.AddMilliseconds(39));
    }
    var last=now.AddMilliseconds(3960);
    Persist(last.AddMilliseconds(299));
    Check(writes==0,"连续置顶不应逐次写盘");
    Persist(last.AddMilliseconds(300));
    Check(writes==1 && Preferences.Load(pinPath).Pin==1,"合并为最后一次选择");
    pinPrefs.Pin=3;pinSave.Changed(last.AddSeconds(1));
    Persist(last.AddSeconds(1),true);Persist(last.AddSeconds(2),true);
    Check(writes==2 && Preferences.Load(pinPath).Pin==3,"退出时保存一次未落盘的选择");
    pinSave.Changed(last);pinSave.Saved();Persist(last.AddSeconds(1));
    Check(writes==2,"其他保存已包含置顶，不应重复写盘");
    pinSave.Changed(now);
    Check(pinSave.Take(clockBack) && pinSave.Deadline==null,"系统时间回拨不应长时间延迟写盘");
    pinPrefs.Profiles.Add(new Profile{Id=Guid.NewGuid()});
    Check(pinPrefs.RefreshResult(1,false)=="已更新 1/2 个账号" && pinPrefs.RefreshResult(0,true)=="Update failed" && pinPrefs.RefreshResult(2,true)=="Quotas updated","部分刷新反馈");
    Console.WriteLine("通过：100 次快速置顶合并为 1 次写盘，退出立即保存，部分成功单独反馈");
    var account = new Profile { Attempt=now };
    account.Accept(view);account.Failed(Problem.Limited,now);
    Check(account.Usage==view && !account.Ready(now.AddSeconds(30),true,false) && account.Ready(now.AddMinutes(3),false,false),"限流");
    account.Failed(Problem.Changed,now);Check(account.Usage==null,"身份变化清除旧数据");
    Console.WriteLine("通过：剩余额度、重置、分组、限流与身份变化");
    if (!OperatingSystem.IsWindows())
    {
        var cli=Path.Combine(temp,"codex test");
        File.Copy(Path.GetFullPath("../tests/fixtures/codex-protocol.py"),cli);
        File.SetUnixFileMode(cli, UnixFileMode.UserRead|UnixFileMode.UserExecute);
        foreach(var mode in new[]{"success","limited","identitychanged","signedout","apikey","timeout"})
        {
            File.WriteAllText(Path.Combine(temp,"scenario.txt"),mode);
            using var stop = new CancellationTokenSource(TimeSpan.FromMilliseconds(mode=="timeout"?400:6000));
            try
            {
                var value=await Codex.Read(cli,temp,stop.Token);
                Check(mode=="success" && value.Windows.Single().Percent=="47%","协议返回值");
            }
            catch (ProbeException e)
            {
                Check((mode,e.Kind) is ("limited",Problem.Limited) or ("identitychanged",Problem.Changed) or ("signedout",Problem.SignedOut) or ("apikey",Problem.Key) or ("timeout",Problem.Timeout),mode+e.Kind);
            }
        }
        Check(File.ReadLines(Path.Combine(temp,"methods.jsonl")).All(line=>JsonSerializer.Deserialize<string>(line) is "initialize" or "initialized" or "account/read" or "account/rateLimits/read"),"只读 RPC");
        Console.WriteLine("通过：实际子进程分片读写、失败分类、取消及只读 RPC");
        var loginPath=Path.Combine(temp,"login fixture");
        File.Copy(Path.GetFullPath("../tests/fixtures/codex-login.py"),loginPath);
        File.SetUnixFileMode(loginPath,UnixFileMode.UserRead|UnixFileMode.UserExecute);
        var isolated=Path.Combine(temp,"accounts",Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(isolated);
        File.WriteAllText(Path.Combine(isolated,"config.toml"),"cli_auth_credentials_store = \"file\"\n");
        File.WriteAllText(Path.Combine(temp,"login-scenario.txt"),"failure");
        Check(!await Codex.Login(loginPath,isolated,default),"失败登录");
        File.WriteAllText(Path.Combine(temp,"login-scenario.txt"),"success");
        Check(await Codex.Login(loginPath,isolated,default) && File.Exists(Path.Combine(isolated,"auth.json")),"模拟账号登录");
        Console.WriteLine("通过：Codex 登录子进程的独立目录、成功及失败");
    }
    string? env=null;
    var prefs=new Preferences();
    var file=Path.Combine(temp,"config.json");
    bool deny=false;
    var profiles=new Profiles(prefs,temp,()=>env,v=>env=v,()=>{if(deny)throw new IOException();prefs.Save(file);});
    profiles.Initialize(temp);
    var other=new Profile { Id=Guid.NewGuid(),Usage=view };
    prefs.Profiles.Add(other);
    Task<Usage> Good(string path) => Task.FromResult(view);
    other.Refreshing=true;
    Check(!other.Available(),"刷新中的目标不能操作");
    await Reject<InvalidOperationException>(()=>profiles.Switch(other,Good));
    other.Refreshing=false;
    await Reject<InvalidOperationException>(()=>profiles.Switch(other,path=> {other.Refreshing=true;return Good(path);}));
    other.Refreshing=false;
    Check(env==null && prefs.Selected==Guid.Empty,"核对期间状态变化不得切换");
    var slow=new Profile {Id=Guid.NewGuid(),Usage=view,Refreshing=true};
    prefs.Profiles.Add(slow);
    Check(other.Available() && !slow.Available(),"慢账号不能锁住其他账号");
    await profiles.Switch(other,Good);
    Check(env==profiles.Home(other.Id) && !Preferences.Load(file).Profiles.Last().Refreshing,"刷新中的状态不得跨启动保存");
    profiles.Restore();
    Console.WriteLine("通过：慢账号隔离、目标刷新互斥、切换中二次检查与重启恢复");
    await Reject<InvalidOperationException>(()=>profiles.Switch(other,_=>Task.FromResult(view with {Email="wrong"})));
    deny=true;await Reject<IOException>(()=>profiles.Switch(other,Good));deny=false;
    Check(env==null && prefs.Selected==Guid.Empty,"写入失败须回滚");
    await profiles.Switch(other,Good);
    Check(Preferences.Load(file).Selected==other.Id && env==profiles.Home(other.Id),"切换持久化");
    prefs.Profiles[0].Accept(view);
    await profiles.Switch(prefs.Profiles[0],Good);
    Check(env==null,"恢复未设置的初始环境");
    env="external";await Reject<InvalidOperationException>(()=>profiles.Switch(other,Good));
    Check(env=="external","保留外部变更");
    string? custom=Path.Combine(temp,"原始配置");
    var prior=custom;
    var customData=new Preferences();
    var customProfiles=new Profiles(customData,temp,()=>custom,v=>custom=v,()=>{});
    customProfiles.Initialize(temp);
    customData.Profiles.Add(other);
    await customProfiles.Switch(other,Good);
    customProfiles.Restore();
    Check(custom==prior && customData.Selected==Guid.Empty && customProfiles.Home(Guid.Empty)==prior,"恢复自定义目录");
    Console.WriteLine("通过：隔离账号、默认路径切换、恢复原环境、身份不符和外部冲突保护");
    var id="20261228-abcdef";
    string url=$"https://data.priceai.cc/v1/snapshots/{id}.json";
    int calls=0;
    Task<byte[]> Get(string address,CancellationToken ct)
    {
        calls++;
        var rows=new [] { new {id=Radar.Plans[0],slug=Radar.Plans[0],platform="ChatGPT",in_stock_count=2,lowest_offer=new {price=107,currency="CNY",status="low_stock"},lowest_price=107,snapshot_generated_at=now}, new {id=Radar.Plans[1],slug=Radar.Plans[1],platform="ChatGPT",in_stock_count=0,lowest_offer=new {price=1,currency="CNY",status="in_stock"},lowest_price=1,snapshot_generated_at=now}, new {id=Radar.Plans[2],slug=Radar.Plans[2],platform="ChatGPT",in_stock_count=10,lowest_offer=new {price=1,currency="USD",status="in_stock"},lowest_price=1,snapshot_generated_at=now} };
        return Task.FromResult(JsonSerializer.SerializeToUtf8Bytes(new { schema_version="price-radar.v1",snapshot_id=id,generated_at=now,stale=false,snapshot_url=url,products=rows }));
    }
    var data=await Radar.Read(null,now,default,Get);
    _=await Radar.Read(data,now,default,Get);
    Check(calls==3 && data.Quotes[Radar.Plans[0]].Price==107 && data.Quotes[Radar.Plans[1]].Price==null && data.Quotes[Radar.Plans[2]].Price==null,"价格与缓存");
    url="https://example.invalid/not-allowed";
    await Reject<InvalidDataException>(()=>Radar.Read(null,now,default,Get));
    var history=prefs.History;
    var plus=Radar.Plans[0];
    var later=data with {Id="later",At=now.AddMinutes(5),Quotes=new(data.Quotes)};
    later.Quotes[plus]=data.Quotes[plus] with {Count=50,At=later.At};
    Check(Radar.SamePrices(data,later) && !Radar.SamePrices(null,later),"仅快照时间、在售数量改变不算变价");
    Check(!Radar.SamePrices(data,later with {Stale=true}),"过期状态必须单独处理");
    later.Quotes[plus]=later.Quotes[plus] with {Warranty=110};
    Check(!Radar.SamePrices(data,later),"质保报价改变");
    later.Quotes[plus]=data.Quotes[plus] with {Price=108};
    Check(!Radar.SamePrices(data,later),"最低价改变");
    later.Quotes[plus]=new(0,null,null,later.At);
    Check(!Radar.SamePrices(data,later),"缺货状态改变");
    later.Quotes.Remove(plus);
    Check(!Radar.SamePrices(data,later),"缺失档位不能提示价格未变");
    Console.WriteLine("通过：区分快照时间、在售数量、质保、价格、缺货与缺失档位");
    Check(Radar.Record(data,history,plus,now)==null,"首次静默");
    data.Quotes[plus]=new(2,105,null,now.AddSeconds(1));
    Check(Radar.Record(data with {Stale=true},history,plus,now)==null && Radar.Record(data,history,plus,now)==105 && Radar.Record(data,history,plus,now)==null,"过期与触发");
    data.Quotes[plus]=new(2,101,null,now.AddSeconds(2));
    Check(Radar.Record(data,history,plus,now)==null && history[plus].Low==101,"冷却");
    Console.WriteLine("通过：报价隔离、币种、库存、下载白名单、缓存复用及低价提醒");
}
finally { Directory.Delete(temp,true); }
