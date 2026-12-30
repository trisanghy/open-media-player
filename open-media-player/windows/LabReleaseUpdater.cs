using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Net.Http;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;

namespace OpenMediaPlayer;

internal record PublishedLab(string Tag,Version Version)
{
    public string SetupName=>"OpenMediaPlayer-"+Version+"-windows-x64-setup.exe";
    public string BaseUrl=>"https://github.com/trisanghy/open-media-player/releases/download/"+Tag+"/";
    public string Label=>Version+" · Lab · "+Tag.Split('-').Last();
}
internal static class LabReleasePolicy
{
    static readonly Regex TagPattern=new(@"^lab-v(\d+\.\d+\.\d+\.\d+)-[0-9a-f]{8}$",RegexOptions.CultureInvariant);
    public static PublishedLab? Tag(string tag)
    {
        var match=TagPattern.Match(tag);
        // Older setup EXEs could install the Stable channel; never execute them.
        if(!match.Success||!Version.TryParse(match.Groups[1].Value,out var version)||version<new Version(0,10,2,316))return null;
        return new PublishedLab(tag,version);
    }
    public static PublishedLab? Release(JsonElement value)
    {
        if(value.ValueKind!=JsonValueKind.Object||!value.TryGetProperty("prerelease",out var pre)||pre.ValueKind!=JsonValueKind.True||
           !value.TryGetProperty("draft",out var draft)||draft.ValueKind!=JsonValueKind.False)return null;
        var release=Tag(value.Text("tag_name"));
        if(release==null||!value.TryGetProperty("assets",out var assets)||assets.ValueKind!=JsonValueKind.Array)return null;
        var names=assets.EnumerateArray().Select(x=>x.Text("name")).ToHashSet();
        return names.Contains(release.SetupName)&&names.Contains("SHA256SUMS.txt")?release:null;
    }
    public static IEnumerable<PublishedLab> Html(string page)
    {
        foreach(Match match in Regex.Matches(page,"href\\s*=\\s*[\"']/trisanghy/open-media-player/releases/tag/(lab-v[0-9.]+-[a-f0-9]{8})[\"']"))
            if(Tag(match.Groups[1].Value) is PublishedLab result)yield return result;
    }
    public static string Checksum(string contents,string filename)
    {
        var pattern=new Regex(@"^([a-fA-F0-9]{64})\s+\*?"+Regex.Escape(filename)+"$");
        var matches=contents.Split('\n').Select(x=>pattern.Match(x.TrimEnd('\r'))).Where(x=>x.Success).ToArray();
        if(matches.Length!=1)throw new InvalidDataException("No unique SHA-256 checksum for the exact Lab setup.");
        return matches[0].Groups[1].Value;
    }
    public static void Test()
    {
        if(Tag("v0.10.2.317")!=null||Tag("lab-v0.10.2.315-12345678")!=null||Tag("lab-v0.10.2.317-12345678")==null)throw new Exception("Lab channel selection");
        string hash=new('a',64);if(Checksum(hash+" *file.exe\r\n","file.exe")!=hash)throw new Exception("Lab checksum");
        try{Checksum(hash+" file.exe\n"+hash+" file.exe","file.exe");throw new Exception("Duplicate checksum accepted");}catch(InvalidDataException){}
    }
}

internal record PublishedStable(string Tag,Version Version) { public string SetupName=>"OpenMediaPlayer-"+Version+"-windows-x64-setup.exe"; public string BaseUrl=>"https://github.com/trisanghy/open-media-player/releases/download/"+Tag+"/"; public string Label=>Version+" · Stable"; } internal static class StableReleasePolicy { static readonly Regex TagPattern=new(@"^v(\d+\.\d+\.\d+(?:\.\d+)?)$",RegexOptions.CultureInvariant); public static PublishedStable? Tag(string tag) { var match=TagPattern.Match(tag); if(!match.Success||!Version.TryParse(match.Groups[1].Value,out var version))return null; return new PublishedStable(tag,version); } public static PublishedStable? Release(JsonElement value) { if(value.ValueKind!=JsonValueKind.Object||!value.TryGetProperty("prerelease",out var pre)||pre.ValueKind!=JsonValueKind.False||!value.TryGetProperty("draft",out var draft)||draft.ValueKind!=JsonValueKind.False)return null; var release=Tag(value.Text("tag_name")); if(release==null||!value.TryGetProperty("assets",out var assets)||assets.ValueKind!=JsonValueKind.Array)return null; var names=assets.EnumerateArray().Select(x=>x.Text("name")).ToHashSet(); return names.Contains(release.SetupName)&&names.Contains("SHA256SUMS.txt")?release:null; } } sealed partial class MainWindow
{
    static readonly HttpClient LabDownloadHttp=new(){Timeout=TimeSpan.FromMinutes(15)};
    static async Task<List<PublishedLab>> PublishedLabReleases(CancellationToken token)
    {
        var result=new List<PublishedLab>();const string repo="trisanghy/open-media-player";
        try{
            using var manifest=await Providers.Json("https://raw.githubusercontent.com/"+repo+"/updates/omp-lab/update-release.json?nocache="+Guid.NewGuid().ToString("N"),token);
            if(LabReleasePolicy.Release(manifest.RootElement) is PublishedLab release)result.Add(release);
        }catch when(!token.IsCancellationRequested){}
        // Always list older published releases too, but retain a verified manifest if API is throttled.
        try{
            using var list=await Providers.Json("https://api.github.com/repos/"+repo+"/releases?per_page=100",token);
            foreach(var row in list.RootElement.EnumerateArray())if(LabReleasePolicy.Release(row) is PublishedLab release)result.Add(release);
        }catch when(!token.IsCancellationRequested){}
        if(result.Count==0){
            foreach(var url in new[]{"https://github.com/"+repo+"/releases?q=lab-v","https://github.com/"+repo+"/releases"}){
                try{
                    string page=Encoding.UTF8.GetString(await Providers.Bytes(url,token,cap:12*1024*1024));
                    // HTML is only discovery: require checksum asset with this exact setup name before listing.
                    foreach(var release in LabReleasePolicy.Html(page).DistinctBy(x=>x.Tag).OrderByDescending(x=>x.Version).Take(8)){
                        try{string sums=Encoding.UTF8.GetString(await Providers.Bytes(release.BaseUrl+"SHA256SUMS.txt",token,cap:512*1024));
                            _=LabReleasePolicy.Checksum(sums,release.SetupName);result.Add(release);}catch when(!token.IsCancellationRequested){}
                    }
                }catch when(!token.IsCancellationRequested){}
                if(result.Count>0)break;
            }
        }
        token.ThrowIfCancellationRequested();return result.DistinctBy(x=>x.Tag).OrderByDescending(x=>x.Version).ToList();
    }

    static async Task<List<PublishedStable>> PublishedStableReleases(CancellationToken token) { var result=new List<PublishedStable>(); const string repo="trisanghy/open-media-player"; try{ using var manifest=await Providers.Json("https://raw.githubusercontent.com/"+repo+"/updates/omp-stable/update-release.json?nocache="+Guid.NewGuid().ToString("N"),token); if(StableReleasePolicy.Release(manifest.RootElement) is PublishedStable release)result.Add(release); }catch when(!token.IsCancellationRequested){} try{ using var list=await Providers.Json("https://api.github.com/repos/"+repo+"/releases?per_page=100",token); foreach(var row in list.RootElement.EnumerateArray())if(StableReleasePolicy.Release(row) is PublishedStable release)result.Add(release); }catch when(!token.IsCancellationRequested){} token.ThrowIfCancellationRequested(); return result.DistinctBy(x=>x.Tag).OrderByDescending(x=>x.Version).ToList(); } void ShowLabReleasePicker()
    {
        var owner=Application.Current.Windows.OfType<Window>().FirstOrDefault(x=>x.IsActive)??this;
        var win=new Window{Title=L("Lab updates","Cập nhật Lab"),Owner=owner,Width=540,Height=410,Background=surface,Foreground=ink,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false};
        var root=new DockPanel{Margin=new Thickness(16)};win.Content=root;
        var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);root.Children.Add(top);
        top.Children.Add(new TextBlock{Text=L("Installed: ","Đã cài: ")+RunningVersion+" · Windows x64 Lab",FontWeight=FontWeights.SemiBold});
        var note=new TextBlock{TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,8,0,8)};top.Children.Add(note);
        var progress=new ProgressBar{Height=5,Minimum=0,Maximum=100,Visibility=Visibility.Collapsed};top.Children.Add(progress);
        var buttons=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right};DockPanel.SetDock(buttons,Dock.Bottom);root.Children.Add(buttons);
        var list=new ListBox{DisplayMemberPath="Label"};root.Children.Add(list);
        using var cancel=new CancellationTokenSource();var token=cancel.Token;bool busy=false,launched=false;
        win.Closed+=(_,_)=>cancel.Cancel();
        async Task Check(){
            if(busy)return;busy=true;buttons.IsEnabled=false;note.Text=L("Checking published Lab releases…","Đang kiểm tra bản phát hành Lab…");
            try{var versions=await PublishedLabReleases(token);if(token.IsCancellationRequested)return;
                list.ItemsSource=versions;list.SelectedIndex=versions.Count>0?0:-1;
                note.Text=versions.Count>0?L("Select a version. The exact Lab setup is verified with SHA-256 before it runs.","Chọn phiên bản. Bộ cài Lab được xác minh SHA-256 trước khi chạy."):L("No complete Lab release found. Stable was not selected.","Không tìm thấy bản Lab đầy đủ. Không chọn Stable.");
            }catch(Exception ex){if(!token.IsCancellationRequested)note.Text=ex.Message;}finally{busy=false;buttons.IsEnabled=true;}
        }
        async Task Install(){
            if(busy||list.SelectedItem is not PublishedLab selected)return;
            if(PopupTheme.Show(win,L("Install Lab ","Cài Lab ")+selected.Version+"? "+L("The player will close to install the selected release.","Trình phát sẽ đóng để cài phiên bản đã chọn."),win.Title,MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return;
            busy=true;buttons.IsEnabled=false;progress.Visibility=Visibility.Visible;progress.IsIndeterminate=true;
            string temp=Path.Combine(Path.GetTempPath(),"omp-lab-setup-"+Guid.NewGuid().ToString("N"));string path=Path.Combine(temp,selected.SetupName);
            try{
                Directory.CreateDirectory(temp);note.Text=L("Downloading verified Lab setup…","Đang tải bộ cài Lab…");
                string sums=Encoding.UTF8.GetString(await Providers.Bytes(selected.BaseUrl+"SHA256SUMS.txt",token,cap:512*1024));
                string expected=LabReleasePolicy.Checksum(sums,selected.SetupName);
                using(var response=await LabDownloadHttp.GetAsync(selected.BaseUrl+selected.SetupName,HttpCompletionOption.ResponseHeadersRead,token)){
                    response.EnsureSuccessStatusCode();if(response.RequestMessage?.RequestUri?.Scheme!="https")throw new InvalidDataException("HTTPS required");
                    long? length=response.Content.Headers.ContentLength;const long cap=1024L*1024*1024;
                    if(length>cap)throw new InvalidDataException("Setup too large");
                    using var input=await response.Content.ReadAsStreamAsync(token);
                    using var output=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None,128*1024,true);
                    byte[] buffer=new byte[128*1024];long total=0;int n;while((n=await input.ReadAsync(buffer,token))>0){
                        total+=n;if(total>cap)throw new InvalidDataException("Setup too large");await output.WriteAsync(buffer.AsMemory(0,n),token);
                        if(length>0){progress.IsIndeterminate=false;progress.Value=100.0*total/length.Value;}
                    }
                    if(length.HasValue&&length.Value!=total)throw new InvalidDataException("Incomplete setup download");
                }
                note.Text=L("Verifying SHA-256…","Đang xác minh SHA-256…");progress.IsIndeterminate=true;
                string actual=await Task.Run(()=>{using var file=File.OpenRead(path);return Convert.ToHexString(SHA256.HashData(file));},token);
                if(!actual.Equals(expected,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("SHA-256 mismatch; setup was not run.");
                token.ThrowIfCancellationRequested();
                using var process=Process.Start(new ProcessStartInfo(path, "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART"){ UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden })??throw new IOException("Cannot start Lab setup");
                launched=true;win.Close();if(owner!=this)owner.Close();Close();
            }catch(Exception ex){if(!token.IsCancellationRequested)note.Text=ex.Message;}
            finally{if(!launched)try{Directory.Delete(temp,true);}catch{}busy=false;buttons.IsEnabled=true;progress.Visibility=Visibility.Collapsed;}
        }
        var cancelBtn=B(L("Cancel","Hủy"),()=>{cancel.Cancel();win.Close();});
        buttons.Children.Add(B(L("Refresh","Làm mới"),async()=>await Check()));
        buttons.Children.Add(B(L("Install selected","Cài bản đã chọn"),async()=>await Install()));
        buttons.Children.Add(B(L("CI builds (ZIP)","Bản CI (ZIP)"),()=>{cancel.Cancel();win.Close();ShowVersionPicker();})); buttons.Children.Add(cancelBtn);
        win.Loaded+=async (_,_)=>await Check();PopupTheme.Apply(win);win.ShowDialog(); } void ShowStableReleasePicker() { var owner=Application.Current.Windows.OfType<Window>().FirstOrDefault(x=>x.IsActive)??this; var win=new Window{Title=L("Stable updates","Cập nhật Stable"),Owner=owner,Width=540,Height=410,Background=surface,Foreground=ink,WindowStartupLocation=WindowStartupLocation.CenterOwner,ShowInTaskbar=false}; var root=new DockPanel{Margin=new Thickness(16)};win.Content=root; var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);root.Children.Add(top); top.Children.Add(new TextBlock{Text=L("Installed: ","Đã cài: ")+RunningVersion+" · Windows x64 Stable",FontWeight=FontWeights.SemiBold}); var note=new TextBlock{TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,8,0,8)};top.Children.Add(note); var progress=new ProgressBar{Height=5,Minimum=0,Maximum=100,Visibility=Visibility.Collapsed};top.Children.Add(progress); var buttons=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right};DockPanel.SetDock(buttons,Dock.Bottom);root.Children.Add(buttons); var list=new ListBox{DisplayMemberPath="Label"};root.Children.Add(list); using var cancel=new CancellationTokenSource();var token=cancel.Token;bool busy=false,launched=false; win.Closed+=(_,_)=>cancel.Cancel(); async Task Check(){ if(busy)return;busy=true;buttons.IsEnabled=false;note.Text=L("Checking published Stable releases…","Đang kiểm tra bản phát hành Stable…"); try{var versions=await PublishedStableReleases(token);if(token.IsCancellationRequested)return; list.ItemsSource=versions;list.SelectedIndex=versions.Count>0?0:-1; note.Text=versions.Count>0?L("Select a version. The exact Stable setup is verified with SHA-256 before it runs.","Chọn phiên bản. Bộ cài Stable được xác minh SHA-256 trước khi chạy."):L("No complete Stable release found.","Không tìm thấy bản Stable đầy đủ."); }catch(Exception ex){if(!token.IsCancellationRequested)note.Text=ex.Message;}finally{busy=false;buttons.IsEnabled=true;} } async Task Install(){ if(busy||list.SelectedItem is not PublishedStable selected)return; if(PopupTheme.Show(win,L("Install Stable ","Cài Stable ")+selected.Version+"? "+L("The player will close to install the selected release.","Trình phát sẽ đóng để cài phiên bản đã chọn."),win.Title,MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return; busy=true;buttons.IsEnabled=false;progress.Visibility=Visibility.Visible;progress.IsIndeterminate=true; string temp=Path.Combine(Path.GetTempPath(),"omp-stable-setup-"+Guid.NewGuid().ToString("N"));string path=Path.Combine(temp,selected.SetupName); try{ Directory.CreateDirectory(temp);note.Text=L("Downloading verified Stable setup…","Đang tải bộ cài Stable…"); string sums=Encoding.UTF8.GetString(await Providers.Bytes(selected.BaseUrl+"SHA256SUMS.txt",token,cap:512*1024)); string expected=LabReleasePolicy.Checksum(sums,selected.SetupName); using(var response=await LabDownloadHttp.GetAsync(selected.BaseUrl+selected.SetupName,HttpCompletionOption.ResponseHeadersRead,token)){ response.EnsureSuccessStatusCode();if(response.RequestMessage?.RequestUri?.Scheme!="https")throw new InvalidDataException("HTTPS required"); long? length=response.Content.Headers.ContentLength;const long cap=1024L*1024*1024; if(length>cap)throw new InvalidDataException("Setup too large"); using var input=await response.Content.ReadAsStreamAsync(token); using var output=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None,128*1024,true); byte[] buffer=new byte[128*1024];long total=0;int n;while((n=await input.ReadAsync(buffer,token))>0){ total+=n;if(total>cap)throw new InvalidDataException("Setup too large");await output.WriteAsync(buffer.AsMemory(0,n),token); if(length>0){progress.IsIndeterminate=false;progress.Value=100.0*total/length.Value;} } if(length.HasValue&&length.Value!=total)throw new InvalidDataException("Incomplete setup download"); } note.Text=L("Verifying SHA-256…","Đang xác minh SHA-256…");progress.IsIndeterminate=true; string actual=await Task.Run(()=>{using var file=File.OpenRead(path);return Convert.ToHexString(SHA256.HashData(file));},token); if(!actual.Equals(expected,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("SHA-256 mismatch; setup was not run."); token.ThrowIfCancellationRequested(); using var process=Process.Start(new ProcessStartInfo(path, "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART"){ UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden })??throw new IOException("Cannot start Stable setup"); launched=true;win.Close();if(owner!=this)owner.Close();Close(); }catch(Exception ex){if(!token.IsCancellationRequested)note.Text=ex.Message;} finally{if(!launched)try{Directory.Delete(temp,true);}catch{}busy=false;buttons.IsEnabled=true;progress.Visibility=Visibility.Collapsed;} } var cancelBtn=B(L("Cancel","Hủy"),()=>{cancel.Cancel();win.Close();}); buttons.Children.Add(B(L("Refresh","Làm mới"),async()=>await Check())); buttons.Children.Add(B(L("Install selected","Cài bản đã chọn"),async()=>await Install())); buttons.Children.Add(cancelBtn); win.Loaded+=async (_,_)=>await Check();PopupTheme.Apply(win);win.ShowDialog();
    }
}
