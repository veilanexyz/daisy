using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using System.Text.Json;

sealed class DaisyWindow : Form
{
    const string Origin="https://daisy.invalid/";
    readonly WebView2 web=new(){Dock=DockStyle.Fill};
    CancellationTokenSource? active;
    Vault? vault;
    bool closing,canClose;
    [STAThread] static void Main()
    {
        using var single=new Mutex(true,@"Local\org.daisyjournal.daisy",out bool first);
        if(!first){MessageBox.Show("Окно daisy уже открыто.");return;}
        ApplicationConfiguration.Initialize();
        Application.Run(new DaisyWindow());
    }
    DaisyWindow()
    {
        Text="daisy";
        Icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        MinimumSize=new Size(390,530);
        Size=new Size(1050,840);
        Controls.Add(web);
        FormClosing+=async (_,e)=>{
            if(canClose||web.CoreWebView2==null||e.CloseReason!=CloseReason.UserClosing)return;
            e.Cancel=true;
            if(closing)return;
            closing=true;
            try{
                await web.CoreWebView2.ExecuteScriptAsync("window.flushDraft && window.flushDraft().then(ok=>{if(ok)window.chrome.webview.postMessage(JSON.stringify({action:'closed',ticket:''}))})");
                await Task.Delay(2500);
            }catch{}
            if(!IsDisposed&&!canClose&&MessageBox.Show("Сохранение не подтверждено. Закрыть daisy и потерять последние изменения?","daisy",MessageBoxButtons.YesNo)==DialogResult.Yes){
                canClose=true;Close();
            }
            closing=false;
        };
        FormClosed+=(_,_)=>{active?.Cancel();vault?.Dispose();};
        Shown+=Initialize;
    }
    async void Initialize(object? sender,EventArgs args)
    {
        try {
            string path=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"daisy","WebView");
            var env=await CoreWebView2Environment.CreateAsync(null,path);
            await web.EnsureCoreWebView2Async(env);
            var browser=web.CoreWebView2;
            browser.Settings.AreDevToolsEnabled=false;
            browser.Settings.AreDefaultContextMenusEnabled=false;
            browser.Settings.AreHostObjectsAllowed=false;
            browser.Settings.IsPasswordAutosaveEnabled=false;
            browser.Settings.IsGeneralAutofillEnabled=false;
            browser.NavigationStarting+=(_,e)=>e.Cancel=e.Uri!=Origin+"index.html";
            browser.NewWindowRequested+=(_,e)=>e.Handled=true;
            browser.PermissionRequested+=(_,e)=>e.State=CoreWebView2PermissionState.Deny;
            browser.AddWebResourceRequestedFilter("*",CoreWebView2WebResourceContext.All);
            browser.WebResourceRequested+=(_,e)=>{
                var uri=e.Request.Uri;
                string file=uri.StartsWith(Origin,StringComparison.Ordinal)?uri[Origin.Length..]:"";
                string mime=file switch {
                    "index.html"=>"text/html; charset=utf-8",
                    "app.js" or "data.js"=>"text/javascript; charset=utf-8",
                    "style.css"=>"text/css; charset=utf-8",
                    "daisy.png" or "cat.png"=>"image/png",
                    _=>""
                };
                var source=mime==""?null:typeof(DaisyWindow).Assembly.GetManifestResourceStream("daisy."+file);
                e.Response=source==null?env.CreateWebResourceResponse(null,404,"Not found",""):
                    env.CreateWebResourceResponse(source,200,"OK","Content-Type: "+mime+"\r\nCache-Control: no-store");
            };
            browser.WebMessageReceived+=Message;
            browser.Navigate(Origin+"index.html");
        } catch {MessageBox.Show("Не удалось открыть интерфейс. Проверь установку Microsoft Edge WebView2 Runtime.","daisy");Close();}
    }
    async void Message(object? sender,CoreWebView2WebMessageReceivedEventArgs args)
    {
        if(args.Source!=Origin+"index.html")return;
        using var job=new CancellationTokenSource();
        string ticket="";
        void Reply(object obj){
            if(!job.IsCancellationRequested&&!IsDisposed)web.CoreWebView2.PostWebMessageAsJson(JsonSerializer.Serialize(obj));
        }
        try {
            using var json=JsonDocument.Parse(args.TryGetWebMessageAsString());
            var msg=json.RootElement;
            ticket=msg.GetProperty("ticket").GetString()!;
            var action=msg.GetProperty("action").GetString();
            if(action=="closed"&&closing){canClose=true;BeginInvoke(new Action(Close));return;}
            if(action=="db"){
                vault??=new Vault(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"daisy","journal.sqlite3"));
                Reply(new {ticket,value=vault.Request(msg)});
                return;
            }
            active?.Cancel();
            if(action=="cancel"||vault==null)return;
            active=job;
            if(action=="host")await Link.Host(vault,code=>Reply(new {ticket,code}),job.Token);
            else await Link.Join(vault,msg.GetProperty("code").GetString()!,job.Token);
            Reply(new {ticket,ok=true});
        } catch {Reply(new {ticket,error=true});}
        finally {if(active==job)active=null;}
    }
}
