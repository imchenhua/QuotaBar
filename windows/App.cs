using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using Forms = System.Windows.Forms;

namespace QuotaBar;

internal sealed partial class Panel : Window
{
    [STAThread]
    public static void Main(string[] args)
    {
        bool demo = args.Contains("--demo");
        string instance = @"Local\QuotaBar.Windows." + (demo ? "Demo" : "Main");
        using var signal = new EventWaitHandle(false, EventResetMode.AutoReset, instance + ".Show");
        using var mutex = new Mutex(true, instance, out bool first);
        if (!first) { signal.Set(); return; }
        Forms.Application.SetHighDpiMode(Forms.HighDpiMode.PerMonitorV2);
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        try
        {
            var window = new Panel(demo);
            var subscription = ThreadPool.RegisterWaitForSingleObject(signal, (_,_) => window.Dispatcher.BeginInvoke(() => window.Present()), null, Timeout.Infinite, false);
            app.Exit += (_,_) => { subscription.Unregister(null); window.Cleanup(); };
            app.Startup += (_,_) => window.Present();
            app.Run();
        }
        catch (Exception ex)
        {
            MessageBox.Show("QuotaBar 启动失败。请检查 %LOCALAPPDATA%\\QuotaBar 的配置和访问权限。\n" + ex.GetType().Name, "QuotaBar", MessageBoxButton.OK,MessageBoxImage.Error);
        }
    }

    private enum Page { Home, Prices, Settings }
    private Page page;
    private readonly Forms.NotifyIcon tray;
    private readonly System.Drawing.Icon icon;
    private readonly Preferences data;
    private readonly Profiles profiles;
    private readonly string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"QuotaBar");
    private string StateFile => Path.Combine(root,"state.json");
    private readonly DispatcherTimer timer = new(DispatcherPriority.Background);
    private readonly PinSave pinSave=new();
    private readonly CancellationTokenSource exit = new();
    private CancellationTokenSource? login, marketRequest;
    private readonly bool demo;
    private bool probing, changing, modal, quitting;
    private bool busy => probing || changing || login != null;
    private bool CanUse(Profile p) => !changing && login==null && p.Available();
    private bool English => data.English ?? CultureInfo.CurrentUICulture.TwoLetterISOLanguageName != "zh";
    private string T(string zh,string en) => English ? en : zh;
    private string? executable;
    private string? message,refreshNotice;
    private DateTimeOffset clearAt, lastHide;

    private void RefreshNotice(Page target,string text)
    {
        if (!IsVisible || page!=target || message!=null || changing || login!=null) return;
        refreshNotice=text;
        clearAt=Now.AddSeconds(4);
        UpdateHeading();
        Schedule();
    }
    private bool storageError;
    private static DateTimeOffset Now => DateTimeOffset.UtcNow;
    private bool Battery => data.Adaptive && Forms.SystemInformation.PowerStatus.PowerLineStatus == Forms.PowerLineStatus.Offline;
    private string? UserHome() => Environment.GetEnvironmentVariable("CODEX_HOME", EnvironmentVariableTarget.User);
    private string Fallback => Environment.GetEnvironmentVariable("CODEX_HOME", EnvironmentVariableTarget.Machine) ?? Environment.GetEnvironmentVariable("CODEX_HOME") ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),".codex");

    private Panel(bool demo)
    {
        this.demo = demo;
        data = demo ? Sample() : Preferences.Load(StateFile);
        profiles = new(data,root,UserHome, value => Environment.SetEnvironmentVariable("CODEX_HOME",value,EnvironmentVariableTarget.User), () => data.Save(StateFile));
        if (!demo)
        {
            profiles.Initialize(Fallback);
            executable = data.Executable is { } path && Codex.IsLocalPath(path) && File.Exists(path) && string.Equals(Path.GetFileName(path),"codex.exe",StringComparison.OrdinalIgnoreCase) ? path : Codex.Locate();
        }
        icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!) ?? (System.Drawing.Icon)System.Drawing.SystemIcons.Application.Clone();
        Icon = Imaging.CreateBitmapSourceFromHIcon(icon.Handle,Int32Rect.Empty,System.Windows.Media.Imaging.BitmapSizeOptions.FromWidthAndHeight(32,32));
        Title = "QuotaBar";
        InitializePanel();
        tray = new Forms.NotifyIcon { Text="QuotaBar", Icon=icon, Visible=true };
        tray.MouseClick += (_,e) =>
        {
            if (e.Button == Forms.MouseButtons.Left)
                Dispatcher.BeginInvoke(() => { if (IsVisible) Dismiss(); else if ((Now-lastHide).TotalMilliseconds > 220) Present(); });
        };
        tray.BalloonTipClicked += (_,_) => Dispatcher.BeginInvoke(() => Present(Page.Prices));
        TrayMenu();
        timer.Tick += (_,_) => { timer.Stop(); Tick(); };
        Microsoft.Win32.SystemEvents.PowerModeChanged += PowerChanged;
        Microsoft.Win32.SystemEvents.TimeChanged += ClockChanged;
        Deactivated += (_,_) => { if (!modal && IsVisible) Dismiss(); };
        Closing += (_,e) => { if (!quitting) { e.Cancel=true; Dismiss(); } };
    }

    private Preferences Sample()
    {
        var p = new Preferences { English=false, Profiles=[] };
        var quotes = new System.Collections.Generic.Dictionary<string,Quote>();
        for(int i=0;i<4;i++) quotes[Radar.Plans[i]] = new(new[]{885,955,791,400}[i],new[]{107,582,970,2900}[i],null,Now.AddMinutes(-i-2));
        p.Market = new("demo",Now,false,quotes);
        p.Profiles.Add(new Profile { Usage=new("work@example.com","plus",[new("Codex",300,98,Now.AddMinutes(92)),new("Codex",10080,83,Now.AddHours(54))],Now) });
        p.Profiles.Add(new Profile { Id=Guid.NewGuid(), Usage=new("lab@example.com","pro",[new("Codex",300,8,Now.AddMinutes(219)),new("Codex",10080,34,Now.AddHours(107))],Now) });
        return p;
    }

    private void TrayMenu()
    {
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add(T("打开 QuotaBar","Open QuotaBar"),null,(_,_)=>Dispatcher.BeginInvoke(()=>Present()));
        menu.Items.Add(T("刷新额度","Refresh quotas"),null,(_,_)=>Dispatcher.BeginInvoke(()=>_ = Refresh(true)));
        menu.Items.Add(T("设置","Settings"),null,(_,_)=>Dispatcher.BeginInvoke(()=>Present(Page.Settings)));
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add(T("退出","Quit"),null,(_,_)=>Dispatcher.BeginInvoke(Quit));
        var old = tray.ContextMenuStrip;
        tray.ContextMenuStrip=menu; old?.Dispose();
    }

    private void Quit()
    {
        if (changing) return;
        quitting=true;
        Application.Current.Shutdown();
    }

    private void PowerChanged(object? sender, Microsoft.Win32.PowerModeChangedEventArgs e)
    {
        if (e.Mode != Microsoft.Win32.PowerModes.Suspend) ClockChanged(sender,e);
    }

    private void ClockChanged(object? sender, EventArgs e) => Dispatcher.BeginInvoke(Tick,DispatcherPriority.Background);

    private void Cleanup()
    {
        quitting=true;
        if (pinSave.Take(Now,closing:true) || storageError) Save();
        Microsoft.Win32.SystemEvents.PowerModeChanged -= PowerChanged;
        Microsoft.Win32.SystemEvents.TimeChanged -= ClockChanged;
        timer.Stop();exit.Cancel();tray.Visible=false;tray.ContextMenuStrip?.Dispose();tray.Dispose();icon.Dispose();
    }

    private void Save()
    {
        if (demo) return;
        var previous=storageError;
        try { data.Save(StateFile);pinSave.Saved();storageError=false; } catch { storageError=true; }
        if (previous!=storageError && IsVisible) Render();
    }

    private void Tell(string text)
    {
        refreshNotice=null;
        message=text;
        clearAt=Now.AddSeconds(4);
        if (IsVisible) Render();
        Schedule();
    }

    private void Present(Page target=Page.Home)
    {
        if (quitting || modal) return;
        page=target==Page.Prices && !data.Prices ? Page.Home : target;
        screen=Forms.Screen.FromPoint(Forms.Cursor.Position);
        message=refreshNotice=null;
        if (!demo && !busy && !profiles.Matches)
        {
            try { profiles.Initialize(Fallback); } catch { storageError=true; }
        }
        if (!data.Pause && !demo)
        {
            if (!busy && executable!=null) _=Refresh(false);
            if (data.Prices && page!=Page.Settings && marketRequest==null) _=Prices(false,opening:true);
        }
        Render(true);
        Show();Position();Activate();Focus();
        Schedule();
    }

    private void Dismiss()
    {
        lastHide=Now;
        Hide();Schedule();
    }

    private bool PollMarket => data.Prices && ((IsVisible && page!=Page.Settings) || data.Alerts);
    private void Schedule()
    {
        timer.Stop();
        if (quitting) return;
        var now=Now;
        DateTimeOffset next=DateTimeOffset.MaxValue;
        if (IsVisible)
        {
            if (page!=Page.Settings) next=now.AddTicks(TimeSpan.TicksPerMinute-now.Ticks%TimeSpan.TicksPerMinute);
            if ((message!=null || refreshNotice!=null) && clearAt<next) next=clearAt;
            if (page==Page.Home)
                foreach (var profile in data.Profiles)
                    if (profile.Usage is { } usage)
                        foreach (var w in usage.Windows)
                            if (w.Reset is {} reset && reset>now && reset<next) next=reset;
        }
        if (!data.Pause && !demo)
        {
            if (!busy && executable!=null)
            {
                var battery=Battery;
                foreach (var p in data.Profiles)
                {
                    var due=p.Due(now,battery);
                    if (due<next) next=due;
                }
            }
            if (PollMarket && marketRequest==null)
            {
                var due=data.MarketDue(now,!IsVisible && Battery);
                if (due<next) next=due;
            }
        }
        if (pinSave.Deadline is {} saveAt && saveAt<next) next=saveAt;
        if (next==DateTimeOffset.MaxValue) return;
        timer.Interval=TimeSpan.FromMilliseconds(Math.Clamp((next-now).TotalMilliseconds+40,100,1800000));
        timer.Start();
    }

    private void Tick()
    {
        if (quitting) return;
        if (pinSave.Take(Now)) Save();
        if (refreshNotice!=null && Now>=clearAt) { refreshNotice=null; if (IsVisible) UpdateHeading(); }
        if (message!=null && Now>=clearAt) { message=null; if (IsVisible) Render(); }
        if (!data.Pause && !demo)
        {
            if (!busy && executable!=null) _=Refresh(false);
            if (PollMarket && marketRequest==null && data.MarketDue(Now,!IsVisible && Battery)<=Now) _=Prices(false);
        }
        if (IsVisible && !renderQueued) UpdateTimes(Now);
        Schedule();
    }

    private async Task Refresh(bool manual)
    {
        if (busy || demo) return;
        if (executable==null)
        {
            if (!manual) return;
            executable=Codex.Locate();
            if (executable==null) { Tell(T("未找到 Codex CLI，请选择 codex.exe","Select codex.exe to connect")); return; }
        }
        var now=Now;
        var battery=Battery;
        var due=data.Profiles.Where(p=>p.Ready(now,manual,battery)).OrderByDescending(p=>p.Id==data.Selected).ToArray();
        if (due.Length==0)
        {
            if (manual)
            {
                var seconds=(int)Math.Ceiling((data.Profiles.Min(p=>p.Due(now,battery,true))-now).TotalSeconds);
                RefreshNotice(Page.Home,T($"请在 {seconds} 秒后重试",$"Retry in {seconds}s"));
            }
            return;
        }
        probing=true;
        foreach (var p in due) p.Refreshing=true;
        UpdateProbeControls();
        using var pool = new SemaphoreSlim(2);
        try
        {
            var binary=executable;
            await Task.WhenAll(due.Select(async p=>
            {
                await pool.WaitAsync();
                try
                {
                    if (exit.IsCancellationRequested) return;
                    string home=profiles.Home(p.Id);
                    var result=await Task.Run(()=>
                    {
                        if (!Codex.IsLocalPath(home)) throw new ProbeException(Problem.Invalid);
                        if (!Directory.Exists(home)) throw new ProbeException(Problem.SignedOut);
                        return Codex.Read(binary,home,exit.Token);
                    });
                    p.Accept(result);
                }
                catch (ProbeException ex) { p.Failed(ex.Kind,Now); }
                catch { p.Failed(Problem.Invalid,Now); }
                finally
                {
                    p.Attempt=Now;
                    p.Refreshing=false;
                    pool.Release();
                    if (IsVisible && page==Page.Home && !renderQueued && accountRows.TryGetValue(p,out var update)) update();
                }
            }));
            Save();
            if (manual) RefreshNotice(Page.Home,data.RefreshResult(due.Count(p=>p.Error==null),English));
        }
        finally { probing=false; UpdateProbeControls();Schedule(); }
    }

    private async Task Prices(bool manual,bool opening=false)
    {
        if (!data.Prices || demo || marketRequest!=null) return;
        var now=Now;
        var due=data.MarketDue(now,!opening && !IsVisible && Battery,manual);
        if (due>now)
        {
            int seconds=(int)Math.Ceiling((due-now).TotalSeconds);
            if (manual) RefreshNotice(Page.Prices,data.Offline ? T($"请在 {seconds} 秒后重试",$"Retry in {seconds}s") : T("刚刚检查过","Just checked"));
            return;
        }
        var old=data.Market;
        using var source=CancellationTokenSource.CreateLinkedTokenSource(exit.Token);
        marketRequest=source;
        if (IsVisible && (page==Page.Prices || page==Page.Home && old==null)) Render();
        try
        {
            var snap=await Task.Run(()=>Radar.Read(old,Now,source.Token));
            if (source.IsCancellationRequested || !data.Prices) return;
            data.Market=snap;data.Offline=false;
            var alert=Radar.Record(snap,data.History,data.Alerts ? Radar.Plans[data.Pin] : null,Now);
            if (alert!=null) tray.ShowBalloonTip(5000,"PriceAI · "+Radar.Name(data.Pin,English),T("本机新低","New local low")+$"  ¥{alert:0.00}",Forms.ToolTipIcon.Info);
            if (manual) RefreshNotice(Page.Prices,Radar.SamePrices(old,snap) ? T("价格未变","Prices unchanged") : T("报价已更新","Prices updated"));
        }
        catch
        {
            if (!source.IsCancellationRequested)
            {
                data.Offline=true;
                if (manual) RefreshNotice(Page.Prices,T("报价失败，60 秒后重试","Failed. Retry in 60s"));
            }
        }
        finally
        {
            marketRequest=null;
            if (!source.IsCancellationRequested) { data.LastCheck=Now; Save(); }
            if (IsVisible && (page!=Page.Settings || storageError)) Render();
            Schedule();
        }
    }

    private bool Confirm(string prompt)
    {
        modal=true;
        try { return MessageBox.Show(this,prompt,"QuotaBar",MessageBoxButton.OKCancel,MessageBoxImage.Information,MessageBoxResult.Cancel)==MessageBoxResult.OK; }
        finally { modal=false; }
    }

    private async Task SignIn(Profile? existing)
    {
        if (busy || demo || executable==null) return;
        using var cts=CancellationTokenSource.CreateLinkedTokenSource(exit.Token);
        login=cts;
        var p=existing ?? new Profile { Id=Guid.NewGuid() };
        Render();
        try
        {
            string home=profiles.Home(p.Id);
            if (!Codex.IsLocalPath(home)) throw new InvalidDataException();
            Directory.CreateDirectory(home);
            if (existing==null) await File.WriteAllTextAsync(Path.Combine(home,"config.toml"),"cli_auth_credentials_store = \"file\"\n",cts.Token);
            if (!await Task.Run(()=>Codex.Login(executable,home,cts.Token))) throw new InvalidOperationException();
            var identity=await Task.Run(()=>Codex.Read(executable,home,cts.Token,true));
            if (existing==null && data.Profiles.Any(x=>x.Usage?.Email.Equals(identity.Email,StringComparison.OrdinalIgnoreCase)==true))
            { Tell(T("该账号已在列表中","Account already listed"));return; }
            if (existing==null) data.Profiles.Add(p);
            p.Error=null;p.Attempt=default;p.Retry=default;p.Usage=null;
            data.Save(StateFile);
            page=Page.Home;
            Tell(T("登录成功","Signed in"));
        }
        catch { Tell(cts.IsCancellationRequested ? T("已取消登录","Sign-in cancelled") : T("未能确认登录，请重新尝试","Could not confirm sign-in. Try again.")); return; }
        finally { login=null; if (IsVisible) Render(); Schedule(); }
        await Refresh(true);
    }

    private async Task Switch(Profile p)
    {
        if (!CanUse(p) || p.Id==data.Selected) return;
        if (demo) { data.Selected=p.Id;Render();return; }
        changing=true;
        try
        {
            if (!data.Confirmed && !Confirm(T("切换将修改你的 Windows 用户变量 CODEX_HOME。新终端会使用所选账号的独立配置和历史。已运行的客户端可能需要重启。可在设置中恢复原目录。","Switch the Windows user variable CODEX_HOME? New terminals use the selected profile’s settings and history. Restart existing clients if needed. Restore the original folder in Settings."))) return;
            data.Confirmed=true;
            Render();
            await profiles.Switch(p, home=>Task.Run(()=>Codex.Read(executable,home,exit.Token,true)));
            Tell(T("默认账号已切换，请新开终端","Default changed. Open a new terminal."));
        }
        catch { Tell(T("切换未完成，请核对登录与 CODEX_HOME","Switch failed. Check sign-in and CODEX_HOME.")); }
        finally { changing=false; if (IsVisible) Render();Schedule(); }
    }

    private void Restore()
    {
        if (busy || demo || data.Selected==Guid.Empty || !Confirm(T("恢复原来的 CODEX_HOME 设置？","Restore the original CODEX_HOME?"))) return;
        try { profiles.Restore(); Tell(T("已恢复原目录，请新开终端","Restored. Open a new terminal.")); }
        catch { Tell(T("未恢复，请检查环境变量","Could not restore. Check environment variables.")); }
    }

    private void ChooseCLI()
    {
        if (demo || busy) return;
        modal=true;
        try
        {
            var picker=new Microsoft.Win32.OpenFileDialog { Title=T("选择可信的 codex.exe","Select a trusted codex.exe"),Filter="Codex|codex.exe",CheckFileExists=true };
            if (picker.ShowDialog(this)!=true || !Codex.IsLocalPath(picker.FileName) || !Path.GetFileName(picker.FileName).Equals("codex.exe",StringComparison.OrdinalIgnoreCase)) return;
            executable=data.Executable=picker.FileName;Save();
            foreach(var p in data.Profiles.Where(p=>p.Error==Problem.Missing)) p.Attempt=default;
            _=Refresh(true);
        }
        finally {modal=false;}
    }

    private void StartCLI(Profile p)
    {
        if (demo || !CanUse(p)) return;
        try
        {
            var info=Codex.Command(executable,profiles.Home(p.Id));
            info.WorkingDirectory=Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            Process.Start(info)?.Dispose();Dismiss();
        }
        catch { Tell(T("无法启动，请检查 Codex CLI","Cannot start Codex CLI")); }
    }

    private void Link(string url)
    {
        if (demo) return;
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute=true })?.Dispose(); }
        catch { Tell(T("无法打开浏览器","Cannot open browser")); }
    }
}
