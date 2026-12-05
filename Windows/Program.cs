using System.Diagnostics;
using System.Net;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

internal static class Program {
    [STAThread] static void Main(string[] args) {
        ApplicationConfiguration.Initialize();
        bool smoke = args.Contains("--smoke-test");
        string home = smoke ? Path.Combine(Path.GetTempPath(), "PairScope-test-" + Guid.NewGuid()) :
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PairScope");
        Directory.CreateDirectory(home);
        using var form = new Dashboard(home, smoke);
        Application.Run(form);
        if (smoke) Environment.ExitCode = form.Passed ? 0 : 1;
    }
}
sealed class Dashboard : Form {
    const string Root = "https://pairscope.invalid/";
    readonly WebView2 view = new() { Dock = DockStyle.Fill };
    readonly string home; readonly bool smoke;
    public bool Passed {get;private set;}
    static readonly HttpClient http = new(new HttpClientHandler {AutomaticDecompression = DecompressionMethods.All}) {
        Timeout=TimeSpan.FromSeconds(14),MaxResponseContentBufferSize=5_000_000
    };
    static readonly string[] symbols = ["VTV","CGDV","SCHD","XLP","QQQ"];
    static readonly Dictionary<string,string> urls = new() {
        ["cnn"]="https://production.dataviz.cnn.io/index/fearandgreed/graphdata",
        ["archive"]="https://raw.githubusercontent.com/whit3rabbit/fear-greed-data/main/fear-greed.csv",
        ["aaii"]="https://www.aaii.com/sentimentsurvey",
        ["table"]="https://quantral.com/blog/stock-market-sentiment",
        ["official"]="https://index.naaim.org/embeddable/table"
    };
    static Dashboard() {
        http.DefaultRequestHeaders.UserAgent.ParseAdd("PairScope/2.0 (+https://github.com/louiestone/PairScope)");
        foreach(var name in new[]{"AAII","NAAIM"}) urls[name+"Report"]="https://www.eoption.com/wp-json/wp/v2/posts?search="+name+"&per_page=5&_fields=link,title,content";
        foreach(var s in symbols) foreach(var h in new[]{"query1","query2"}) urls[h+s]=$"https://{h}.finance.yahoo.com/v8/finance/chart/{s}?range=2y&interval=1d&includePrePost=false";
    }
    public Dashboard(string path,bool test) {
        home=path; smoke=test; Text="PairScope"; Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        MinimumSize=new Size(395,560); Size=new Size(470,820); StartPosition=FormStartPosition.CenterScreen;
        try {var a=JsonSerializer.Deserialize<int[]>(File.ReadAllText(Path.Combine(home,"window.json")));
            if(a?.Length==4 && a[2]>=395 && a[3]>=560 && Screen.AllScreens.Any(s=>s.WorkingArea.IntersectsWith(new Rectangle(a[0],a[1],Math.Min(100,a[2]),30)))) {
                StartPosition=FormStartPosition.Manual; Bounds=new Rectangle(a[0],a[1],a[2],a[3]);}
        } catch {}
        Controls.Add(view); Shown+=async (_,_)=>await Start();
        FormClosing+=(_,_)=>{if(WindowState==FormWindowState.Normal&&!smoke) try {File.WriteAllText(Path.Combine(home,"window.json"),JsonSerializer.Serialize(new[]{Left,Top,Width,Height}));}catch{}};
    }
    async Task Start() {
        try {
            var env=await CoreWebView2Environment.CreateAsync(null,Path.Combine(home,"WebView"));
            await view.EnsureCoreWebView2Async(env);
            var web=view.CoreWebView2;
            web.SetVirtualHostNameToFolderMapping("pairscope.invalid",Path.Combine(AppContext.BaseDirectory,"web"),CoreWebView2HostResourceAccessKind.Deny);
            web.Settings.AreDefaultContextMenusEnabled=false; web.Settings.AreDevToolsEnabled=false;
            web.NavigationStarting+=(_,e)=>{if(!e.Uri.StartsWith(Root,StringComparison.Ordinal))e.Cancel=true;};
            web.NewWindowRequested+=(_,e)=>e.Handled=true;
            web.PermissionRequested+=(_,e)=>e.State=CoreWebView2PermissionState.Deny;
            web.WebMessageReceived+=async (_,e)=>{
                if(!e.Source.StartsWith(Root,StringComparison.Ordinal))return;
                int id=0;
                try {using var doc=JsonDocument.Parse(e.WebMessageAsJson);var r=doc.RootElement; id=r.GetProperty("id").GetInt32();
                    var key=r.GetProperty("key").GetString()??"";
                    if(key=="pin"){TopMost=r.GetProperty("on").GetBoolean(); Reply(id,"ok",null);return;}
                    if(smoke && key=="finish"){Passed=r.GetProperty("on").GetBoolean();Close();return;}
                    if(smoke && key=="ping"){Reply(id,"pong",null);return;}
                    if(!urls.TryGetValue(key,out var url) || smoke)throw new InvalidOperationException("请求不可用");
                    var body=await http.GetStringAsync(url);Reply(id,body,null);
                }catch(Exception ex){Reply(id,null,ex.Message);}
            };
            web.Navigate(Root+"index.html"+(smoke?"?test=1":""));
        }catch(Exception ex){
            if(!smoke && MessageBox.Show("启动失败，请确认已安装 Microsoft Edge WebView2 Runtime。\n打开微软官方下载页面？\n\n"+ex.Message,"PairScope",MessageBoxButtons.YesNo)==DialogResult.Yes)
                Process.Start(new ProcessStartInfo("https://developer.microsoft.com/microsoft-edge/webview2/"){UseShellExecute=true});
            Close();
        }
    }
    void Reply(int id,string? data,string? error) {if(!IsDisposed&&!Disposing&&view.CoreWebView2!=null)view.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(new {id,data,error}));}
}
