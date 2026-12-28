using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace QuotaBar;

internal sealed partial class Panel
{
    private Forms.Screen screen = Forms.Screen.FromPoint(Forms.Cursor.Position);
    private readonly StackPanel header = new(), body = new();
    private readonly ScrollViewer scroll = new() { HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled, VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
    private readonly Border shell = new();
    private bool dark;
    private Brush Ink => dark ? Paint(0xF3F6F6) : Paint(0x192327);
    private Brush Muted => dark ? Paint(0xADBBBF) : Paint(0x58666D);
    private Brush Line => dark ? Paint(0x39454A) : Paint(0xE0E6E9);
    private Brush Accent => dark ? Paint(0x56DEBB) : Paint(0x00775F);
    private Brush Tint => dark ? Paint(0x143F38) : Paint(0xDAF6ED);
    private Brush Warn => dark ? Paint(0xFFB073) : Paint(0xA34C0E);
    private Brush Surface => dark ? Paint(0x192124) : Paint(0xFFFFFF);
    private static readonly Dictionary<int,Brush> colors = new();
    private static Brush Paint(int rgb)
    {
        if (colors.TryGetValue(rgb,out var found)) return found;
        var brush=new SolidColorBrush(Color.FromRgb((byte)(rgb>>16),(byte)(rgb>>8),(byte)rgb));
        brush.Freeze();return colors[rgb]=brush;
    }

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    private void Position()
    {
        if (!IsVisible || ActualHeight < 1) return;
        var dpi=VisualTreeHelper.GetDpi(this);
        var area=screen.WorkingArea;
        int width=(int)Math.Ceiling(ActualWidth*dpi.DpiScaleX), height=(int)Math.Ceiling(ActualHeight*dpi.DpiScaleY);
        int gap=(int)(10*dpi.DpiScaleX);
        int x=area.Right-width-gap, y=area.Bottom-height-gap;
        if(area.Top>screen.Bounds.Top) y=area.Top+gap;
        if(area.Left>screen.Bounds.Left) x=area.Left+gap;
        SetWindowPos(new WindowInteropHelper(this).Handle,IntPtr.Zero,Math.Max(area.Left,x),Math.Max(area.Top,y),0,0,0x0015);
    }

    private void InitializePanel()
    {
        Width=394; SizeToContent=SizeToContent.Height; WindowStyle=WindowStyle.None; ResizeMode=ResizeMode.NoResize;
        Topmost=true;ShowInTaskbar=false; AllowsTransparency=true; Background=Brushes.Transparent;
        UseLayoutRounding=true; SnapsToDevicePixels=true; FontFamily=new FontFamily("Segoe UI, Microsoft YaHei UI");
        shell.BorderThickness=new Thickness(1);shell.CornerRadius=new CornerRadius(14);shell.Padding=new Thickness(15,10,15,12);
        var layout=new DockPanel();
        DockPanel.SetDock(header,Dock.Top);layout.Children.Add(header);scroll.Content=body;layout.Children.Add(scroll);
        shell.Child=layout;Content=shell;
        SizeChanged+=(_,_)=>Position();
        DpiChanged+=(_,_)=>Dispatcher.BeginInvoke(()=> {Render();Position();});
        PreviewKeyDown+=(_,e)=>
        {
            bool ctrl=(Keyboard.Modifiers&ModifierKeys.Control)!=0;
            if(e.Key==Key.Escape) { if(page==Page.Home) Dismiss(); else Navigate(Page.Home); }
            else if (ctrl && e.Key==Key.OemComma) Navigate(Page.Settings);
            else if ((ctrl && e.Key==Key.R) || e.Key==Key.F5) Reload();
            else if (ctrl && page==Page.Prices && e.Key>=Key.D1 && e.Key<=Key.D4) Pin(e.Key-Key.D1);
            else return;
            e.Handled=true;
        };
    }

    private void Reload()
    {
        if(page==Page.Prices) _=Prices(true);else if(page==Page.Home) _=Refresh(true);
    }
    private void Navigate(Page target)
    {
        if (target==page) return;
        page=target;message=refreshNotice=null;Render(true);Schedule();
    }
    private TextBlock Text(string value, double size=13, Brush? color=null, bool bold=false, bool wrap=false) => new()
    {
        Text=value, Foreground=color??Ink, FontSize=size, FontWeight=bold?FontWeights.SemiBold:FontWeights.Normal,
        TextTrimming=TextTrimming.CharacterEllipsis,TextWrapping=wrap?TextWrapping.Wrap:TextWrapping.NoWrap,
        VerticalAlignment=VerticalAlignment.Center,ToolTip=value.Length>38 ? value : null
    };
    private static StackPanel Stack(params UIElement[] children)
    {
        var stack=new StackPanel();foreach(var child in children) stack.Children.Add(child);return stack;
    }
    private static Grid Row(UIElement main,params UIElement[] right)
    {
        var row=new Grid(); row.ColumnDefinitions.Add(new ColumnDefinition());row.Children.Add(main);
        foreach(var child in right)
        {
            row.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
            Grid.SetColumn(child,row.ColumnDefinitions.Count-1);
            if (child is FrameworkElement el) el.Margin=new Thickness(7,0,0,0);
            row.Children.Add(child);
        }
        return row;
    }
    private Border Divider(double gap=9) => new() {Background=Line,Height=1,Margin=new Thickness(0,gap,0,gap)};
    private static readonly ControlTemplate centered=ButtonTemplate(HorizontalAlignment.Center);
    private static readonly ControlTemplate stretched=ButtonTemplate(HorizontalAlignment.Stretch);
    private static ControlTemplate ButtonTemplate(HorizontalAlignment alignment)
    {
        var border=new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty,new CornerRadius(7));
        border.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.PaddingProperty,new TemplateBindingExtension(Control.PaddingProperty));
        var presenter=new FrameworkElementFactory(typeof(ContentPresenter));
        presenter.SetValue(FrameworkElement.VerticalAlignmentProperty,VerticalAlignment.Center);
        presenter.SetValue(FrameworkElement.HorizontalAlignmentProperty,alignment);
        border.AppendChild(presenter);
        return new ControlTemplate(typeof(Button)){VisualTree=border};
    }
    private Brush ButtonFill(bool selected,bool hover) => hover
        ? selected ? (dark?Paint(0x24584E):Paint(0xC3EDDF)) : (dark?Paint(0x303B40):Paint(0xEEF3F5))
        : selected ? Tint : Brushes.Transparent;
    private Button ActionButton(object content, Action action, string hint, bool selected=false, bool enabled=true, int? plan=null)
    {
        var b=new Button {Content=content is string s ? Text(s,12,selected ? Accent : Ink,true) : content,
            Cursor=Cursors.Hand,Background=selected?Tint:Brushes.Transparent,ToolTip=hint,Padding=new Thickness(7,5,7,5),
            MinHeight=29,MinWidth=29,HorizontalContentAlignment=HorizontalAlignment.Stretch,IsEnabled=enabled,Opacity=enabled?1:0.5};
        AutomationProperties.SetName(b,hint);
        b.IsEnabledChanged+=(_,_)=>b.Opacity=b.IsEnabled ? 1 : 0.5;
        b.Template=content is string ? centered : stretched;
        void Hover(object sender,MouseEventArgs e) => b.Background=ButtonFill(plan.HasValue ? data.Pin==plan : selected,b.IsMouseOver);
        b.MouseEnter+=Hover;b.MouseLeave+=Hover;
        b.Click+=(_,_)=>action();return b;
    }
    private Button Glyph(string code,string hint,Action action,bool enabled=true)
    {
        var icon=Text(code,15);icon.FontFamily=new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
        icon.HorizontalAlignment=HorizontalAlignment.Center;
        return ActionButton(icon,action,hint,false,enabled);
    }
    private void Add(FrameworkElement item,double top=0)
    {
        if(top>0) item.Margin=new Thickness(0,top,0,0);
        body.Children.Add(item);
    }

    private readonly List<Action<DateTimeOffset>> timeLabels=[];
    private readonly Dictionary<Profile,Action> accountRows=new();
    private readonly Dictionary<Profile,Action> accountControls=new();
    private Button? refreshButton;
    private TextBlock? refreshStatus;
    private void UpdateProbeControls()
    {
        if (!IsVisible || renderQueued || page==Page.Prices) return;
        if (page==Page.Settings || accountRows.Count!=data.Profiles.Count)
        {
            Render();
            return;
        }
        if (refreshButton!=null) refreshButton.IsEnabled=!demo && !busy;
        if (refreshStatus!=null) refreshStatus.Visibility=probing ? Visibility.Visible : Visibility.Collapsed;
        foreach (var update in accountControls.Values) update();
    }
    private bool renderQueued;
    private void UpdateTimes(DateTimeOffset now)
    {
        foreach (var update in timeLabels) update(now);
    }

    private void Render(bool transition=false)
    {
        if (quitting) return;
        if (transition)
        {
            renderQueued=false;
            BuildPage(true);
            return;
        }
        if (!IsVisible || renderQueued) return;
        renderQueued=true;
        Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Render,()=>
        {
            if (!renderQueued) return;
            renderQueued=false;
            if (!quitting && IsVisible) BuildPage(false);
        });
    }

    private TextBlock heading=null!;
    private void UpdateHeading()
    {
        heading.Text=refreshNotice ?? (page switch { Page.Home=>"QuotaBar",Page.Prices=>T("ChatGPT 代充比价","ChatGPT prices"),_=>T("设置","Settings") });
        heading.ToolTip=refreshNotice;
        heading.FontSize=refreshNotice==null ? 16 : 12;
        heading.Foreground=refreshNotice==null ? Ink : Accent;
    }

    private void BuildPage(bool transition)
    {
        timeLabels.Clear();
        accountRows.Clear();accountControls.Clear();
        refreshButton=null;refreshStatus=null;
        pinChoices.Clear();lowLabel=null;
        try { dark=Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme",1) is int x && x==0; }
        catch { dark=false; }
        shell.Background=Surface;shell.BorderBrush=Line;
        header.Children.Clear();body.Children.Clear();
        var left=new DockPanel();
        if(page==Page.Home) left.Children.Add(new Image {Source=Icon, Width=26,Height=26,Margin=new Thickness(0,0,6,0)});
        else left.Children.Add(Glyph("\uE72B",T("返回","Back"),()=>Navigate(Page.Home)));
        if(demo || data.Pause)
        {
            var badge=new Border { Child=Text(demo?T("示例","Demo"):T("已暂停","Paused"),11,Warn), Margin=new Thickness(8,0,0,0) };
            DockPanel.SetDock(badge,Dock.Right);left.Children.Add(badge);
        }
        heading=Text("",16,Ink,true);
        UpdateHeading();left.Children.Add(heading);
        var right=new StackPanel { Orientation=Orientation.Horizontal };
        if(page==Page.Settings) right.Children.Add(Text("2.7.0 Preview 3",12,Muted));
        else
        {
            bool active=page==Page.Home ? probing : marketRequest!=null;
            refreshStatus=Text(T("刷新中…","Updating…"),11,Muted);
            refreshStatus.Visibility=active ? Visibility.Visible : Visibility.Collapsed;
            right.Children.Add(refreshStatus);
            refreshButton=Glyph("\uE72C",T("刷新","Refresh")+"  Ctrl+R",Reload,!demo && (page==Page.Home ? !busy : !active));
            right.Children.Add(refreshButton);
            if(page==Page.Home) right.Children.Add(Glyph("\uE713",T("设置","Settings")+"  Ctrl+,",()=>Navigate(Page.Settings)));
        }
        right.Children.Add(Glyph("\uE8BB",T("收起到托盘","Hide to tray")+"  Esc",Dismiss));
        header.Children.Add(Row(left,right));header.Children.Add(Divider(8));
        if(storageError) Add(Text(T("设置保存失败，请检查本地目录权限","Could not save settings. Check folder permissions."),12,Warn,false,true));
        if(message!=null) Add(Text(message,12,Accent,false,true),3);
        if(login!=null) Add(Row(Text(T("请在浏览器完成登录","Complete sign-in in your browser"),13,Accent),ActionButton(T("取消","Cancel"),()=>login?.Cancel(),T("取消登录","Cancel sign-in"))),4);
        if(changing) Add(Text(T("正在核对账号…","Checking account…"),12,Muted),4);
        if(page==Page.Home) Dashboard();else if(page==Page.Prices) Comparison();else SettingsPage();
        scroll.MaxHeight=Math.Max(130,Math.Min(626,screen.WorkingArea.Height / VisualTreeHelper.GetDpi(this).DpiScaleY-105));
        if(transition)
        {
            scroll.ScrollToTop();
            if(SystemParameters.ClientAreaAnimation) body.BeginAnimation(OpacityProperty,new DoubleAnimation(0.35,1,TimeSpan.FromMilliseconds(145)){FillBehavior=FillBehavior.Stop});
        }
        if(transition && IsVisible) Position();
    }

    private string ErrorText(Problem kind) => kind switch
    {
        Problem.Missing=>T("未找到 Codex CLI","Codex CLI not found"),
        Problem.SignedOut=>T("请使用 ChatGPT 账号登录","Sign in with ChatGPT"),
        Problem.Key=>T("API Key 不提供订阅额度","API keys have no subscription quotas"),
        Problem.Changed=>T("登录已变化，请刷新","Account changed. Refresh to verify."),
        Problem.Limited=>T("请求已限流，稍后自动重试","Rate limited. Retrying later."),
        Problem.Timeout=>T("读取超时，请检查网络","Timed out. Check the connection."),
        _=>T("未能读取额度，请检查 CLI 和网络","Check Codex CLI and the connection.")
    };
    private void Dashboard()
    {
        if (executable==null && !demo)
        {
            Add(Text(T("连接 Codex","Connect Codex"),16,Ink,true),5);
            Add(Text(T("安装 Codex CLI 后，选择 codex.exe 即可查看账号额度。","Install Codex CLI and select codex.exe to view quotas."),13,Muted,false,true),5);
            Add(Row(ActionButton(T("选择 codex.exe","Select codex.exe"),ChooseCLI,"Codex CLI",true),ActionButton(T("安装说明 ↗","Install guide ↗"),()=>Link("https://github.com/openai/codex"),"Codex")),9);
        }
        else
        {
            int index=0;
            foreach(var p in data.Profiles.OrderByDescending(p=>p.Id==data.Selected))
            {
                if(index++>0) Add(Divider());
                var host=new StackPanel();
                var clocks=new List<Action<DateTimeOffset>>();
                Add(host);
                timeLabels.Add(now=> { foreach(var tick in clocks) tick(now); });
                accountRows[p]=()=>BuildAccount(p,host,clocks);
                accountRows[p]();
            }
        }
        if(!data.Prices) return;
        Add(Divider(11));
        var q=Cached(data.Pin);
        var caption=PriceStamp(q,12);caption.Margin=new Thickness(0,3,0,0);
        var line=Stack(Text(Radar.Name(data.Pin,English)+T(" 比价"," prices"),13,Ink,true),caption);
        var amount=Text(Price(q),14,Accent,true);
        Add(ActionButton(Row(line,amount,Text("›",20,Muted)),()=>Navigate(Page.Prices),T("查看四档订阅报价","Compare subscription prices")));
    }

    private void BuildAccount(Profile p,StackPanel host,List<Action<DateTimeOffset>> clocks)
    {
        host.Children.Clear();clocks.Clear();
        void Append(FrameworkElement item,double top)
        {
            item.Margin=new Thickness(0,top,0,0);
            host.Children.Add(item);
        }
        var u=p.Usage;
        var name=Text(u?.Email ?? (p.Id==Guid.Empty?T("默认账号","Default account"):T("GPT 账号","GPT account")),14,Ink,true);
        name.ToolTip=u?.Email;
        string plan=u?.Plan.ToLowerInvariant() switch {"prolite"=>"Pro Lite","plus"=>"Plus","pro"=>"Pro","free"=>"Free",_=>u?.Plan ?? ""};
        var tools=new List<UIElement>{ Text(plan,12,Muted) };
        Button? signIn=null;
        accountControls[p]=()=>
        {
            foreach (var item in tools) if (item is Button button) button.IsEnabled=CanUse(p);
            if (signIn!=null) signIn.IsEnabled=!busy;
        };
        if(u!=null && !demo) tools.Add(Glyph("\uE756",T("用此账号打开 Codex 终端","Open Codex with this account"),()=>StartCLI(p),CanUse(p)));
        if(data.Profiles.Count>1)
        {
            if(p.Id==data.Selected) tools.Add(Text(T("当前","Current"),12,Accent,true));
            else if(u!=null) tools.Add(ActionButton(T("切换","Switch"),()=>_=Switch(p),T("切换默认 Codex 目录","Switch the default Codex home"),true,CanUse(p)));
        }
        Append(Row(name,tools.ToArray()),3);
        if(u!=null)
        {
            string? group=null;
            foreach(var w in u.Windows)
            {
                if(group!=w.Bucket && !w.Bucket.Equals("codex",StringComparison.OrdinalIgnoreCase)) Append(Text(w.Bucket,12,Muted,true),6);
                group=w.Bucket;Append(Quota(w,clocks),7);
            }
        }
        if(p.Error is {} error)
        {
            Append(Text(ErrorText(error)+(u!=null ? T(" · 上次数据"," · Cached") : ""),12,Warn,false,true),6);
            if(error is Problem.SignedOut or Problem.Key)
            {
                signIn=ActionButton(T("浏览器登录","Sign in via browser"),()=>_=SignIn(p),T("登录 ChatGPT","Sign in to ChatGPT"),true,!busy);
                Append(signIn,6);
            }
        }
        else if(u==null) Append(Text(data.Pause && !probing ? T("已暂停，按 Ctrl+R 读取额度","Paused. Press Ctrl+R to check quotas.") : T("正在读取额度…","Reading quotas…"),12,Muted),6);
        else
        {
            var stamp=Text(T("上次更新 ","Last update ")+u.Fetched.ToLocalTime().ToString("MM/dd HH:mm"),12,Warn);
            void UpdateStamp(DateTimeOffset now) => stamp.Visibility=now-u.Fetched>TimeSpan.FromMinutes(30) ? Visibility.Visible : Visibility.Collapsed;
            UpdateStamp(Now);clocks.Add(UpdateStamp);Append(stamp,4);
        }
    }

    private Grid Quota(WindowLimit w,List<Action<DateTimeOffset>> clocks)
    {
        Brush tone=w.Left<=5 ? (dark?Paint(0xFF8F87):Paint(0xC53835)) : w.Left<=20 ? Warn : (dark?Paint(0x41CEAA):Paint(0x13AB89));
        var row=new Grid();
        foreach(var width in new[]{50,0,90,93}) row.ColumnDefinitions.Add(new ColumnDefinition { Width=width==0 ? new GridLength(1,GridUnitType.Star) : new GridLength(width) });
        row.Children.Add(Text(w.Label(English),12,Muted));
        var bar=new Grid { Height=6, VerticalAlignment=VerticalAlignment.Center };
        bar.Children.Add(new Border {CornerRadius=new CornerRadius(3), Background=Line});
        if(w.Left>0) bar.Children.Add(new Border { CornerRadius=new CornerRadius(3),Background=tone, RenderTransform=new ScaleTransform(w.Left/100,1) });
        Grid.SetColumn(bar,1);row.Children.Add(bar);
        var left=Text("",14,w.Left<=20?tone:Ink,true);
        left.TextAlignment=TextAlignment.Right;Grid.SetColumn(left,2);row.Children.Add(left);
        var reset=Text("",12,Muted);reset.TextAlignment=TextAlignment.Right;
        void UpdateQuota(DateTimeOffset now)
        {
            bool pending=w.Pending(now);
            bar.Opacity=pending ? 0 : 1;
            left.Foreground=pending ? Muted : w.Left<=20?tone:Ink;
            left.Text=w.Remaining(now,English);
            reset.Text=pending ? "—" : w.Countdown(now,English);
        }
        UpdateQuota(Now);clocks.Add(UpdateQuota);
        reset.ToolTip=w.Reset?.ToLocalTime().ToString("f") ?? T("未提供重置时间","Reset time unavailable");
        Grid.SetColumn(reset,3);row.Children.Add(reset);return row;
    }

    private Quote? Cached(int index) => data.Market?.Quotes.GetValueOrDefault(Radar.Plans[index]);
    private string Price(Quote? q) => q?.Price is decimal value ? $"¥{value:0.00}"+(page==Page.Home?T(" 起","+"):"") : q?.Count==0 ? T("缺货","Sold out") : "—";
    private TextBlock PriceStamp(Quote? q,double size)
    {
        var label=Text("",size,Muted);
        void UpdatePrice(DateTimeOffset now)
        {
            var tag=q==null ? (marketRequest!=null ? T("读取中…","Loading…") : data.Offline ? T("获取失败","Unavailable") : T("暂无报价","No price")) :
                data.Market!.Stale || !q.Fresh(now) ? T("旧报价","Stale") : data.Offline ? T("上次报价","Cached") : T("更新于","Updated");
            label.Text=(page==Page.Home ? "PriceAI · " : "") + tag + (q==null ? "" : " "+q.At.ToLocalTime().ToString(q.At.LocalDateTime.Date==now.LocalDateTime.Date?"HH:mm":"MM/dd HH:mm"));
        }
        UpdatePrice(Now);timeLabels.Add(UpdatePrice);
        return label;
    }

    private readonly List<(Button Button,TextBlock Name)> pinChoices=[];
    private TextBlock? lowLabel;
    private void UpdatePin(int index)
    {
        var (choice,name)=pinChoices[index];
        bool pinned=index==data.Pin;
        name.Text=(pinned ? "✓  " : "")+Radar.Name(index,English);
        name.Foreground=pinned ? Accent : Ink;
        choice.Background=ButtonFill(pinned,choice.IsMouseOver);
        AutomationProperties.SetItemStatus(choice,pinned ? T("已置顶","Pinned") : "");
        if (!pinned || lowLabel==null) return;
        var history=data.History.GetValueOrDefault(Radar.Plans[index]);
        string low=history==null ? T("暂无记录","No history") : $"¥{history.Low:0.00}";
        lowLabel.Text=Radar.Name(index,English)+T(" · 本机最低 "," · Local low ")+low;
    }

    private void Comparison()
    {
        lowLabel=Text("",12,Muted);
        for(int i=0;i<Radar.Plans.Length;i++)
        {
            int index=i;
            var q=Cached(i);
            var name=Text("",14,Ink,true);
            var title=Row(name,Text(Price(q),15,Ink,true));
            string stock=q==null ? "" : q.Count+T(" 条有货报价"," in stock");
            if(q?.Warranty is decimal w) stock+=T(" · 质保 "," · Warranty ")+$"¥{w:0.00}";
            var caption=Row(Text(stock,11.5,Muted),PriceStamp(q,11.5));caption.Margin=new Thickness(0,5,0,0);
            var choice=ActionButton(Stack(title,caption),()=>Pin(index),T("置顶 ","Pin ")+Radar.Name(i,English)+$"  Ctrl+{i+1}",plan:index);
            pinChoices.Add((choice,name));
            UpdatePin(index);
            var link=Glyph("\uE8A7",T("在 PriceAI 查看渠道","View offers on PriceAI"),()=>Link("https://priceai.cc/products/"+Radar.Plans[index]),!demo);
            Add(Row(choice,link),4);
        }
        Add(Divider());
        Toggle(T("置顶套餐新低提醒","Notify on new local low"),data.Alerts,v=>data.Alerts=v);
        Add(lowLabel,4);
        Add(Row(Text(T("第三方报价，非官方售价","Third-party offers"),12,Muted),ActionButton("PriceAI ↗",()=>Link("https://priceai.cc/channels"),"PriceAI",false,!demo)),6);
    }

    private void Pin(int index)
    {
        if (index==data.Pin || page!=Page.Prices) return;
        var previous=data.Pin;
        data.Pin=index;
        UpdatePin(previous);UpdatePin(index);
        if (!demo) { pinSave.Changed(Now);Schedule(); }
    }
    private void Toggle(string title,bool value,Action<bool> apply)
    {
        var button=ActionButton(Row(Text(title),Text(value ? T("开","On") : T("关","Off"),12,value?Accent:Muted,true)),()=> { apply(!value);Save();Render();Schedule(); },title);
        AutomationProperties.SetName(button,title+" "+(value?T("开","On"):T("关","Off")));
        Add(button,3);
    }

    private void SettingsPage()
    {
        Add(Text(T("GPT 账号","GPT accounts"),12,Muted,true),4);
        foreach(var p in data.Profiles)
        {
            var name=Text(p.Usage?.Email ?? T("暂未登录","Not signed in"),13);
            if(p.Id==data.Selected) Add(Row(name,Text(T("当前","Current"),12,Accent,true)),8);
            else if(p.Id==Guid.Empty) Add(Row(name,Text(T("原目录","Original"),12,Muted)),8);
            else Add(Row(name,ActionButton(T("移除","Remove"),()=>
            {
                if(busy || !Confirm(T("仅从列表移除，保留本地 Codex 目录？","Remove from the list but keep the local Codex directory?"))) return;
                data.Profiles.Remove(p);Save();Render();Schedule();
            },T("移除账号","Remove account"),false,!busy && !demo)),3);
        }
        Add(ActionButton(T("＋ 添加 GPT 账号","＋ Add GPT account"),()=>_=SignIn(null),T("使用浏览器登录独立账号","Sign in to a separate account"),true,!busy && !demo && executable!=null),10);
        if(data.Selected!=Guid.Empty && !demo) Add(ActionButton(T("恢复原来的 Codex 目录","Restore original Codex home"),Restore,"CODEX_HOME",false,!busy),3);
        Add(Divider());
        Add(ActionButton(Row(Text("Codex CLI"),Text(executable==null ? T("选择路径…","Browse…") : T("更改路径…","Change…"),12,Accent)),ChooseCLI,executable??"codex.exe",false,!busy && !demo));
        Add(ActionButton(Row(Text(T("语言","Language")),Text(data.English==null ? T("跟随系统","System"):English?"English":"简体中文",12,Accent)),()=>
        {
            data.English=data.English switch {null=>false,false=>true,true=>null};Save();TrayMenu();Render();
        },T("切换语言","Switch language")),2);
        Toggle(T("显示 PriceAI 订阅比价","Show PriceAI prices"),data.Prices,v=> {data.Prices=v;if(!v){marketRequest?.Cancel();data.LastCheck=default;}});
        Toggle(T("暂停后台刷新","Pause background refresh"),data.Pause,v=>data.Pause=v);
        Toggle(T("电池供电时降频","Refresh less often on battery"),data.Adaptive,v=>data.Adaptive=v);
        Add(Divider());
        Add(ActionButton(T("退出 QuotaBar","Quit QuotaBar"),Quit,T("退出","Quit"),false,!changing));
    }
}
