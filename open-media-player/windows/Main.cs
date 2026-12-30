using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Media.Animation;
using System.Windows.Shell;
using System.Windows.Threading;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using LibVLCSharp.Shared;
using LibVLCSharp.WPF;
using MediaPlayer=LibVLCSharp.Shared.MediaPlayer;
using System.Diagnostics;
using Microsoft.Win32;
using WImage=System.Windows.Controls.Image;
namespace OpenMediaPlayer;
static class Program {
 [STAThread] static void Main(string[] args){
  if(args.Contains("--self-test")){
   // A WinExe has no reliable console; never let a test exception escape into
   // Windows Error Reporting (which can leave a headless CI process waiting).
   string? report=Environment.GetEnvironmentVariable("OMP_SELF_TEST_LOG");
   void Trace(string message){
    try{Console.WriteLine(message);}catch{}
    if(!string.IsNullOrWhiteSpace(report))try{File.AppendAllText(report,DateTime.UtcNow.ToString("O")+" "+message+Environment.NewLine);}catch{}
   }
   try{Trace("SELF-TEST START");Test(Trace);Trace("SELF-TEST PASS");Environment.Exit(0);}
   catch(Exception ex){Trace("SELF-TEST FAIL: "+ex);Environment.Exit(1);}
   return;
  }
  string log=Environment.GetEnvironmentVariable("OMP_CRASH_LOG")??Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"OpenMediaPlayer","crash.log");
  void Report(object? error){try{Directory.CreateDirectory(Path.GetDirectoryName(log)!);File.AppendAllText(log,DateTime.UtcNow.ToString("O")+" "+error+Environment.NewLine);}catch{}}
  AppDomain.CurrentDomain.UnhandledException+=(_,e)=>Report(e.ExceptionObject);
  try{Core.Initialize();var app=new Application();WindowChromeTheme.Install(app);PopupTheme.Install(app);app.DispatcherUnhandledException+=(_,e)=>Report(e.Exception);app.Run(new MainWindow(args));}catch(Exception ex){Report(ex);throw;}
 }
 static void Test(Action<string> trace){
  var root=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString());Directory.CreateDirectory(root);
  if(Environment.GetEnvironmentVariable("CI")=="true"){
   var setupPath=Path.Combine(AppContext.BaseDirectory,"OpenMediaPlayer.Setup.exe");
   if(!File.Exists(setupPath))throw new Exception("Missing native Setup executable in CI");
   using var setupCheck=Process.Start(new ProcessStartInfo(setupPath,"--verify-payload"){UseShellExecute=false,CreateNoWindow=true})??throw new Exception("Cannot start setup verification");
   if(!setupCheck.WaitForExit(60000)||setupCheck.ExitCode!=0)throw new Exception("Setup embedded payload verification failed");
   trace("Setup embedded payload and version verified");
  }
  trace("Windows Lab shortcut, reorder and slideshow policies");
  WindowsParityTests.Run();
  ParityTests.Run();
  trace("video crop bounds and viewport math");
  var centerCrop=VideoViewport.Crop(1920,1080,2,0,0,0);var edgeCrop=VideoViewport.Crop(1920,1080,2,1,-1,0);if(centerCrop!=(960,540,480,270)||edgeCrop!=(960,540,960,0))throw new Exception("Video crop center/edge regression");
  trace("library fixtures and external selections");
  try{foreach(var f in new[]{"a.mkv","b.mp3","c.jpg","d.m3u","ignore.txt"})File.WriteAllText(Path.Combine(root,f),"");
   if(Library.Scan(new[]{root,root}).Count!=4)throw new Exception("Scanner");
    var externalSelection=Library.ExternalFiles(new[]{Path.Combine(root,"c.jpg"),Path.Combine(root,"ignore.txt"),Path.Combine(root,"c.jpg")});
    if(externalSelection.Count!=1||externalSelection[0].Name!="c.jpg")throw new Exception("External selection order and deduplication");
    var externalNested=Directory.CreateDirectory(Path.Combine(root,"nested"));File.WriteAllText(Path.Combine(externalNested.FullName,"hidden-video.mp4"),"");
    var externalSiblings=Library.ExternalSiblings(externalSelection);
    if(!externalSiblings.Select(e=>e.Name).SequenceEqual(new[]{"a.mkv","b.mp3","c.jpg"}))throw new Exception("External folder: immediate media only");
    if(Library.ExternalSiblings(Library.ExternalFiles(new[]{Path.Combine(root,"d.m3u")})).Count!=0)throw new Exception("No implicit playlist import");
    Directory.Delete(externalNested.FullName,true);
   trace("playlist and HLS parsing");
   var playlist=Library.Parse("#EXTM3U\n#EXTINF:-1 group-title=\"News\",VTV\nhttps://example.com/live\nhttps://example.com/live\na.mkv",new Uri(Path.Combine(root,"d.m3u")));
   if(playlist.Count!=2||playlist[0].Group!="News"||!playlist[1].Uri.IsFile)throw new Exception("M3U");
   if(!Library.Hls("#EXTM3U\n#EXT-X-TARGETDURATION:6"))throw new Exception("HLS");
   var endpoint=new Uri("https://example.com/get");
   if(Library.Parse("<html>Login required</html>",endpoint).Count!=0||Library.Parse("{\"error\":\"unauthorized\"}",endpoint).Count!=0||Library.Parse("#EXTM3U\n#EXTINF:-1,Test\nrelative.ts",endpoint).Count!=1||Library.Parse("https://example.com/live",endpoint).Count!=1)throw new Exception("Remote IPTV playlist validation");
   trace("lyric parsing, export and credit");
   var lyrics=Library.Lrc("[offset:500]\n[00:01.50][00:03.00]Test");if(lyrics.Count!=2||lyrics[0].Seconds!=2)throw new Exception("Lyrics");
   if(Library.ExportLyrics(lyrics,"",true,.5)!="[00:01.50]Test\n[00:03.00]Test"||Library.ExportLyrics(lyrics,"",false)!="Test\nTest"||Library.ExportLyrics(Array.Empty<Lyric>(),"Plain words",false)!="Plain words")throw new Exception("Lyrics export");
   var credited=Library.CreditedLyrics("Plain words",false);
   if(credited!="Plain words\n\nShared via Open Media Player by trisanghy\n"||Library.CreditedLyrics(credited,false)!=credited||Library.WithoutExportCredit(credited)!="Plain words"||Library.CreditedLyrics("[00:01.50]Test",true)!="[00:01.50]Test\n"||Library.CreditedLyrics("[00:08.00]Final words",true,10)!="[00:08.00]Final words\n"||Library.CreditedLyrics("[00:06.00]Final words\n[00:07.50]",true,10)!="[00:06.00]Final words\n[00:07.50]Shared via Open Media Player by trisanghy\n[00:09.00]\n")throw new Exception("Lyrics export credit");
   var finalLrc=Library.CreditedLyrics("[00:01.50]Test",true,10);
   if(finalLrc!="[00:01.50]Test\n[00:05.00]Shared via Open Media Player by trisanghy\n[00:09.00]\n"||Library.CreditedLyrics(finalLrc,true,10)!=finalLrc||Library.WithoutExportCredit(finalLrc)!="[00:01.50]Test\n[00:09.00]")throw new Exception("Timed credit and final blank");
   var shortOutro=Library.CreditedLyrics("[00:06.00]Final words\n[00:07.50]",true,10);if(Library.CreditedLyrics(shortOutro,true,10)!=shortOutro)throw new Exception("Short outro credit idempotence");
   trace("lyric lookup and import");
   var variants=LyricsLookup.ManualQueries("Hy Vong","Tang Nhat Tue","hy vong tang nhat tue;Hy Vong");
   if(!variants.Any(q=>q.Contains("q=hy%20vong%20tang%20nhat%20tue"))||!variants.Any(q=>q.Contains("track_name=Hy%20Vong")&&q.Contains("artist_name=Tang%20Nhat%20Tue")))throw new Exception("Multi-query lyric search");
   var exactLyric=new ManualLyric("2","Hy Vong","Tang Nhat Tue","",181,"[00:01.00]test","");var otherLyric=new ManualLyric("1","Hy Vong","Other Artist","",181,"","test");
   if(!LyricsLookup.MergeManual(new[]{otherLyric,exactLyric,exactLyric},"Hy Vong","Tang Nhat Tue",180.7).Select(x=>x.Id).SequenceEqual(new[]{"2","1"}))throw new Exception("Lyric ranking and deduplication");
   var localCredit=MainWindow.ParseImportedLyrics(finalLrc,"Test","Artist",10);
   if(localCredit==null||Library.Lrc(localCredit.Synced).Count!=3||Library.Lrc(localCredit.Synced)[1].Text!=Library.ExportCredit||Library.Lrc(localCredit.Synced)[2].Text!="")throw new Exception("Manual import must preserve credit and blank cue");
   var imported=MainWindow.ParseImportedLyrics("1\n00:00:02,500 --> 00:00:04,000\nTest","Test","Artist",10);if(imported==null||!imported.HasTiming||Library.Lrc(imported.Synced)[0].Seconds!=2.5)throw new Exception("Manual SRT to LRC");
   trace("title, fuzzy search and ranking");
   if(Library.TitleYear(new Uri(Path.Combine(root,"Example.Movie.2022.1080p.mkv"))).Title!="Example Movie")throw new Exception("Title");
   if(!Library.Matches("Điện ảnh Việt Nam","dien anh viet")||!Library.Resumable(15,60)||Library.Resumable(58,60))throw new Exception("Search/resume");
   if(!Library.Matches("Những bức tranh màu","nbtm")||!Library.Matches("01_Những-bức tranh màu.mp3","N B T M")||!Library.Matches("Đường về nhà","dvn")||!Library.Matches("Những bức tranh màu","nhung buc")||Library.Matches("Những bức tranh màu","ntm")||Library.MatchRank("Những bức tranh màu","nbtx")!=1)throw new Exception("Word-initial search");
   if(Library.MatchRank("Những bức tranh màu","nbmt")!=1||Library.MatchRank("Những bức tranh màu","nbtm")!=0||Library.MatchRank("Những bức tranh màu","nhugn buc")!=1||Library.MatchRank("Những bức tranh màu","nhung bucc")!=1||Library.MatchRank("Những bức tranh màu","nhung bc")!=null||Library.Matches("Những bức tranh màu","zzzz")||Library.MatchRank("Đường về nhà","duon ve nha")!=1)throw new Exception("Typo-tolerant search");
   if(LyricsLookup.Key("Chưa Bao Giờ")!="chua bao gio"||LyricsLookup.Artist("Trung Quan Idol")!="trung quan"||LyricsLookup.Clean("01 - Chưa Bao Giờ (Official Audio).mp3")!="Chưa Bao Giờ"||LyricsLookup.Similarity("chua bao gio","chua bao go")<.85)throw new Exception("Fuzzy Vietnamese lyrics");
   using(var sample=JsonDocument.Parse("{\"trackName\":\"Chưa Bao Giờ\",\"artistName\":\"Trung Quân\",\"duration\":245,\"plainLyrics\":\"test\"}")){
    var titles=LyricsLookup.Titles("Chua Bao Gio","Chua Bao Gio_Official Audio","Trung Quan Idol");
    if(LyricsLookup.Score(titles,"Trung Quan Idol",245,sample.RootElement)==null||LyricsLookup.Score(titles,"Other Artist",245,sample.RootElement)!=null||LyricsLookup.Score(titles,"Trung Quan Idol",390,sample.RootElement)!=null)throw new Exception("Lyrics ranking");
   }
   trace("collection and playback policy");
   var song=Entry.From(new Uri(Path.Combine(root,"b.mp3")));var another=Entry.From(new Uri(Path.Combine(root,"another.mp3")));
   var photo=Entry.From(new Uri(Path.Combine(root,"c.jpg")));
   var mixed=new[]{song,photo,another};if(Library.NextEntry(mixed,song,RepeatMode.Off,true,true)!=photo||Library.NextEntry(mixed,song,RepeatMode.Off,true)!=another||Library.CollectionFiles(mixed,new[]{photo.Location,song.Location,photo.Location},new[]{song}).Single()!=photo)throw new Exception("Mixed collection policy");
   if(!Library.IsWithinFolder(new Uri(Path.Combine(root,"child","test.m3u")),root)||Library.IsWithinFolder(new Uri(root+"-other/test.m3u"),root)||Library.IsWithinFolder(new Uri("https://example.com/a.m3u"),root))throw new Exception("Folder boundary");
   var searchQueue=Library.SearchPlayback(new[]{song,another,another},another);
   if(searchQueue.Count!=2||searchQueue[0]!=another||Library.NextEntry(searchQueue,another,RepeatMode.Off,true)!=song||Library.NextEntry(searchQueue,another,RepeatMode.One,true)!=another)throw new Exception("Search playback context");
   var pair=new[]{song,another};if(Library.NextEntry(pair,song,RepeatMode.Off,true)!=another||Library.NextEntry(pair,another,RepeatMode.Off,true)!=null||Library.NextEntry(pair,another,RepeatMode.All,true)!=song||Library.NextEntry(pair,song,RepeatMode.One,true)!=song||Library.NextEntry(pair,song,RepeatMode.One,false)!=another||!Library.NearEnd(59.6,60)||Library.NearEnd(30,60))throw new Exception("Repeat and EOF policy");
   if(!Library.AudioEndFallback(true,false,false,false,false,false,59.8,60,.6)||!Library.AudioEndFallback(true,false,false,false,false,true,60,60,1.3)||Library.AudioEndFallback(true,false,true,false,false,false,60,60,2)||Library.AudioEndFallback(true,false,false,true,false,false,60,60,2)||Library.AudioEndFallback(true,false,false,false,true,false,60,60,2)||Library.AudioEndFallback(true,false,false,false,false,false,30,60,2))throw new Exception("Audio EOF fallback");
    if(!Library.AudioEndFallback(true,false,false,false,false,false,2.84,2.92,.6)||Library.AudioEndFallback(true,false,true,false,false,false,2.84,2.92,2)||Library.AudioEndFallback(true,false,false,true,false,false,2.84,2.92,2))throw new Exception("Short MP4 EOF regression");
   var candidates=Library.ShuffleCandidates(Library.Scan(new[]{root}).Concat(new[]{another,another}),song);
   if(candidates.Count!=1||candidates[0].Location!=another.Location||Library.ShuffleCandidates(Library.Scan(new[]{root}),song).Count!=0)throw new Exception("Shuffle category isolation");
   if(LyricsLookup.Repair("Ä‘á»«ng BuÃ´ng Tay Anh")!="đừng Buông Tay Anh"||LyricsLookup.Repair("Chưa Bao Giờ")!="Chưa Bao Giờ")throw new Exception("Metadata encoding");
   trace("folder exclusion and media classification");
   var blocked=Path.Combine(root,"excluded");var nested=Path.Combine(blocked,"deep");var sibling=Path.Combine(root,"excluded-other");
   foreach(var dir in new[]{nested,sibling}){Directory.CreateDirectory(dir);File.WriteAllText(Path.Combine(dir,"song.mp3"),"");}
   if(Library.Scan(new[]{root}).Count!=6)throw new Exception("Recursive scan");
   var filtered=Library.Scan(new[]{root,nested},new[]{blocked});
   if(filtered.Count!=5||filtered.Any(e=>e.Uri.LocalPath.StartsWith(blocked+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))||!filtered.Any(e=>e.Uri.LocalPath.StartsWith(sibling+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase)))throw new Exception("Recursive exclusion");
   if(Library.Scan(new[]{root},new[]{root}).Count!=0)throw new Exception("Hidden root");
   foreach(var ext in new[]{"flac","alac","wav","aiff","ape","wv","tta","tak","aifc","caf","w64","dsf","dff","thd","oga"})if(Entry.KindOf(new Uri(Path.Combine(root,"lossless."+ext)))!="Music")throw new Exception("Lossless classification: "+ext);
   var hlsFile=Path.Combine(root,"live.m3u8");var listFile=Path.Combine(root,"channels.m3u8");var manifest="#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsegment.ts";File.WriteAllText(hlsFile,manifest);File.WriteAllText(listFile,"#EXTM3U\n#EXTINF:-1,Channel\nhttps://example.com/live.m3u8");var classified=Library.Scan(new[]{root});if(classified.First(x=>x.Uri.LocalPath==hlsFile).Kind!="IPTV / Streams"||classified.First(x=>x.Uri.LocalPath==listFile).Kind!="Playlists"||Library.Parse(manifest,new Uri(hlsFile)).Count!=0)throw new Exception("HLS/playlist classification");
   var source=new StreamSource(new Uri(listFile).AbsoluteUri,playlist);
   var restoredSource=JsonSerializer.Deserialize<StreamSource>(JsonSerializer.Serialize(source));
   if(restoredSource==null||restoredSource.Location!=source.Location||!restoredSource.Entries.SequenceEqual(playlist))throw new Exception("IPTV source persistence");
   trace("rotation snap");
   var snap=new QuarterTurnSnap();if(snap.Step(80,6)!=90||snap.Step(90,5)!=90||snap.Step(90,5)!=90||snap.Step(90,4)!=91)throw new Exception("Rotation snap");
   Console.WriteLine("Windows library regression PASS");
  }finally{Directory.Delete(root,true);}
 }
}
sealed class QuarterTurnSnap {
 double? raw,shown,held,escaped;
 public void Reset(){raw=shown=held=escaped=null;}
 static double Wrap(double a){a%=360;return a>180?a-360:a< -180?a+360:a;}
 public double Step(double current,double delta){
  if(!double.IsFinite(current)||!double.IsFinite(delta))return current;
  if(shown is double display&&Math.Abs(Wrap(current-display))>.0001)Reset();
  if(raw==null){raw=current;var nearest=Math.Round(current/90)*90;if(Math.Abs(current-nearest)<.0001)held=nearest;}
  double previous=raw??current,candidate=previous+delta,output=candidate;
  if(held is double locked){var distance=candidate-locked;if(Math.Abs(distance)<=9)output=locked;else{candidate=locked+distance-Math.Sign(distance)*9;output=candidate;held=null;escaped=locked;}}
  else{if(escaped is double released&&Math.Abs(candidate-released)>5)escaped=null;var nearest=Math.Round(candidate/90)*90;if(Math.Abs(candidate-nearest)<=5&&(escaped!=nearest||Math.Abs(candidate-nearest)<Math.Abs(previous-nearest))){held=nearest;escaped=null;output=nearest;}}
  raw=candidate;shown=output;return Wrap(output);
 }
}
sealed partial class MainWindow:Window {
 // Hosted CI has no physical audio endpoint. Dummy output is restricted to smoke testing.
 readonly LibVLC engine=Environment.GetEnvironmentVariable("CI")=="true"&&Environment.GetEnvironmentVariable("MEDIA_SMOKE_REPORT")!=null?new LibVLC("--aout=dummy"):new LibVLC();readonly MediaPlayer player;Media? media;
 readonly Preferences prefs=Preferences.Load();
 readonly List<Entry> library=new(),queue=new(),history=new();readonly List<Entry> playbackList=new(),playedBack=new(),playedForward=new();bool explicitPlaybackList,mixedPlaybackList,showingTrackList,flippingTrackList;readonly Grid musicFaces=new(){ClipToBounds=true};readonly DockPanel trackListFace=new(){Margin=new Thickness(10)};readonly ListBox trackList=new();readonly List<string> temps=new();
 readonly string[] sections={"Home","Now playing","Recently played","Favorites","Videos","Music","Photos","Playlists","IPTV / Streams"};
 Entry? current;string section="Home";bool shuffle,updating,fullscreen,closing;long playbackGeneration;bool endHandled,observedPlayback,userPausedPlayback;double audioClockPosition;DateTime audioClockChanged=DateTime.UtcNow,audioSeekUntil=DateTime.MinValue;double lastPlayingPosition,lastPlayingLength;readonly List<Button> repeatButtons=new(),shuffleButtons=new();string tmdb="",subKey="",subToken="";
 CancellationTokenSource? enrichment,subtitles,scan;List<Lyric> lyrics=new();double lyricOffset,subtitleOffset;int lastLyric=-1;
  void RestoreTiming(Entry e){lyricOffset=e.Kind=="Music"?prefs.LyricOffsets.GetValueOrDefault(e.Location):0;subtitleOffset=e.Kind=="Videos"?prefs.SubtitleOffsets.GetValueOrDefault(e.Location):0;}
  void AdjustLyricTiming(double delta,bool reset=false){if(current is not Entry e||e.Kind!="Music")return;lyricOffset=reset?0:Math.Clamp(lyricOffset+delta,-3600,3600);if(lyricOffset==0)prefs.LyricOffsets.Remove(e.Location);else prefs.LyricOffsets[e.Location]=lyricOffset;prefs.Save();}
  void AdjustSubtitleTiming(double delta,bool reset=false){if(current is not Entry e||e.Kind!="Videos")return;subtitleOffset=reset?0:Math.Clamp(subtitleOffset+delta,-3600,3600);if(subtitleOffset==0)prefs.SubtitleOffsets.Remove(e.Location);else prefs.SubtitleOffsets[e.Location]=subtitleOffset;prefs.Save();ApplySubtitleTiming();}
  void ApplySubtitleTiming(){if(current?.Kind!="Videos"||!double.IsFinite(subtitleOffset))return;long delay=(long)Math.Round(-subtitleOffset*1000000);if(player.SpuDelay!=delay)player.SetSpuDelay(delay);}
  static string TimingText(double offset)=>offset.ToString("+0.0;-0.0;0.0")+" s";
 readonly SolidColorBrush panel=new(Color.FromRgb(27,28,38)),accent=new(Color.FromRgb(184,140,250)),surface=new(Color.FromRgb(17,18,24)),ink=new(Colors.White),buttonFill=new(Color.FromRgb(48,43,65));
 readonly WrapPanel homeTiles=new(){Margin=new Thickness(16)};readonly StackPanel home=new(){Margin=new Thickness(16)};readonly DispatcherTimer scanTicker=new(){Interval=TimeSpan.FromMinutes(1)};
 double? pendingResume;DateTime lastSaved=DateTime.MinValue;bool startupPausePending,startupPauseIssued;
 void SaveSession(){if(Environment.GetEnvironmentVariable("CI")=="true"||current==null||!current.Uri.IsFile)return;var time=Math.Max(0,player.Time/1000.0);prefs.LastSession=current;prefs.LastSessionPosition=pendingResume??pendingSeek??(player.Length>0&&player.Time>=player.Length-500?0:time);prefs.Save();}
 void RestoreSession(){
  if(prefs.StartupVideo is Entry pinned&&pinned.Kind=="Videos"&&pinned.Uri.IsFile&&File.Exists(pinned.Uri.LocalPath)){SetPlaybackList(new[]{pinned},pinned);explicitPlaybackList=false;Enqueue(new[]{pinned});Play(pinned);pendingResume=null;return;}
  if(prefs.SlideshowAutoStart&&prefs.LastSession is Entry photo&&photo.Kind=="Photos"&&photo.Uri.IsFile&&File.Exists(photo.Uri.LocalPath)){SetPlaybackList(new[]{photo},photo);explicitPlaybackList=false;Enqueue(new[]{photo});Play(photo);if(prefs.SlideshowFullscreen&&!photoFocus)EnterPhotoFullscreen();StartSlideshow();return;}
  if(!prefs.ReopenLastFile||prefs.LastSession is not Entry item||!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath)||item.Kind=="Playlists"||(item.Kind=="IPTV / Streams"&&!SourceAccepted(item)))return;var pos=prefs.RestoreLastPosition?prefs.LastSessionPosition:0;SetPlaybackList(new[]{item},item);explicitPlaybackList=false;Enqueue(new[]{item});CancelTrackTransition();PlayNow(item,pos,!prefs.AutoplayRestoredFile);SaveSession();}
 void SaveProgress(){SaveSession();if(Environment.GetEnvironmentVariable("CI")=="true"||current?.Kind!="Videos"||!current.Uri.IsFile||player.Length<=15000)return;var t=player.Time/1000.0;var len=player.Length/1000.0;if(Library.Resumable(t,len))prefs.Resume[current.Location]=t;else if(t>=len-8)prefs.Resume.Remove(current.Location);if(prefs.Resume.Count>500)prefs.Resume=prefs.Resume.Where(x=>prefs.History.Any(e=>e.Location==x.Key)).ToDictionary(x=>x.Key,x=>x.Value);prefs.Save();}
 static ImageSource LoadWindowIcon(){
  // The WPF decoder may reject an embedded ICO. Never make app startup depend on it.
  try{var bitmap=BitmapFrame.Create(new Uri("pack://application:,,,/OpenMediaPlayer.ico"),BitmapCreateOptions.None,BitmapCacheOption.OnLoad);bitmap.Freeze();return bitmap;}catch{}
  var drawing=new DrawingGroup();
  drawing.Children.Add(new GeometryDrawing(new SolidColorBrush(Color.FromRgb(65,45,103)),null,new RectangleGeometry(new Rect(0,0,64,64),13,13)));
  drawing.Children.Add(new GeometryDrawing(Brushes.White,null,Geometry.Parse("M 24,15 L 48,32 24,49 Z")));
  var fallback=new DrawingImage(drawing);fallback.Freeze();return fallback;
 }
 // Native macOS reference palette and reusable Windows vector glyphs.
 readonly SolidColorBrush softAccent=new(),selectionAccent=new(),outline=new(),sidebarFill=new(),mutedInk=new(),accentInk=new(Colors.Black),musicScrim=new(Color.FromArgb(110,0,0,0)),fullscreenSurface=new(Color.FromArgb(230,27,28,38)),transportFill=new(),transportBorder=new(),cardBorderBrush=new(),cardHoverBorderBrush=new(),hoverPillBrush=new();
 readonly RadialGradientBrush windowBackdrop=new(){Center=new Point(0,0),GradientOrigin=new Point(0,0),RadiusX=.92,RadiusY=.92};
 readonly LinearGradientBrush cardNormalBrush=new(){StartPoint=new Point(.5,0),EndPoint=new Point(1,1)},cardSelectedBrush=new(){StartPoint=new Point(.5,0),EndPoint=new Point(1,1)},playButtonGradient=new(){StartPoint=new Point(.5,0),EndPoint=new Point(.5,1)};
 internal Brush AccentBrush=>accent;
 internal Brush InkBrush=>ink;
 internal Brush MutedInkBrush=>mutedInk;
 internal Brush GradientBrush=>artworkGradient;
 internal Brush CardNormalBrush=>cardNormalBrush;
 internal Brush CardSelectedBrush=>cardSelectedBrush;
 internal Brush CardBorderBrush=>cardBorderBrush;
 internal Brush CardHoverBorderBrush=>cardHoverBorderBrush;
 internal Brush SelectionAccentBrush=>selectionAccent;
 internal Brush HoverPillBrush=>hoverPillBrush;
 static double RelativeLuminance(Color c){double L(byte v){double s=v/255.0;return s<=.04045?s/12.92:Math.Pow((s+.055)/1.055,2.4);}return .2126*L(c.R)+.7152*L(c.G)+.0722*L(c.B);}
 readonly LinearGradientBrush artworkGradient=new();
 static Color Blend(Color a,Color b,double t)=>Color.FromRgb((byte)(a.R+(b.R-a.R)*t),(byte)(a.G+(b.G-a.G)*t),(byte)(a.B+(b.B-a.B)*t));
 static Color WithAlpha(Color c,byte a)=>Color.FromArgb(a,c.R,c.G,c.B);
 bool musicBackdropActive;
 void UpdateChromeTranslucency(){
  bool light=prefs.Theme=="Light Minimal";
  var pane=panel.Color;
  sidebarFill.Color=musicBackdropActive?WithAlpha(pane,light?(byte)32:(byte)54):WithAlpha(pane,light?(byte)204:(byte)178);
  transportFill.Color=musicBackdropActive?WithAlpha(pane,light?(byte)130:(byte)106):WithAlpha(pane,light?(byte)238:(byte)222);
 }
 void ApplyTheme(){
  (Color bg,Color pane,Color a,Color fg)=prefs.Theme switch {
   "Midnight Blue"=>(Color.FromRgb(19,23,33),Color.FromRgb(33,41,54),Color.FromRgb(107,166,237),Color.FromRgb(232,237,245)),
   "Forest Green"=>(Color.FromRgb(18,36,28),Color.FromRgb(36,61,51),Color.FromRgb(140,199,171),Colors.White),
   "Pure Black"=>(Colors.Black,Color.FromRgb(28,28,28),Colors.White,Colors.White),
   "Light Minimal"=>(Color.FromRgb(240,240,240),Colors.White,Color.FromRgb(115,71,191),Color.FromRgb(24,24,30)),
   _=>(Color.FromRgb(22,20,26),Color.FromRgb(38,37,43),Color.FromRgb(161,168,204),Color.FromRgb(235,235,242))};
  bool light=prefs.Theme=="Light Minimal";
  surface.Color=bg;panel.Color=pane;accent.Color=a;ink.Color=fg;accentInk.Color=RelativeLuminance(a)>.179?Colors.Black:Colors.White;
  musicScrim.Color=light?Color.FromArgb(130,255,255,255):Color.FromArgb(118,0,0,0);
  fullscreenSurface.Color=Color.FromArgb(236,pane.R,pane.G,pane.B);
  buttonFill.Color=WithAlpha(Blend(pane,a,.14),light?(byte)220:(byte)215);
  softAccent.Color=WithAlpha(a,light?(byte)24:(byte)28);
  selectionAccent.Color=WithAlpha(a,light?(byte)38:(byte)50);
  outline.Color=WithAlpha(fg,light?(byte)28:(byte)28);
  transportBorder.Color=WithAlpha(fg,light?(byte)24:(byte)22);
  cardBorderBrush.Color=WithAlpha(a,light?(byte)42:(byte)38);
  cardHoverBorderBrush.Color=WithAlpha(a,light?(byte)110:(byte)98);
  hoverPillBrush.Color=WithAlpha(a,light?(byte)22:(byte)26);
  mutedInk.Color=Blend(pane,fg,.62);
  UpdateChromeTranslucency();
  windowBackdrop.GradientStops.Clear();
  windowBackdrop.GradientStops.Add(new GradientStop(Blend(bg,a,light?.08:.16),0));
  windowBackdrop.GradientStops.Add(new GradientStop(bg,1));
  cardNormalBrush.GradientStops.Clear();
  cardNormalBrush.GradientStops.Add(new GradientStop(pane,0));
  cardNormalBrush.GradientStops.Add(new GradientStop(Blend(pane,a,.07),1));
  cardSelectedBrush.GradientStops.Clear();
  cardSelectedBrush.GradientStops.Add(new GradientStop(pane,0));
  cardSelectedBrush.GradientStops.Add(new GradientStop(Blend(pane,a,.22),1));
  playButtonGradient.GradientStops.Clear();
  playButtonGradient.GradientStops.Add(new GradientStop(a,0));
  playButtonGradient.GradientStops.Add(new GradientStop(Blend(pane,a,.62),1));
  artworkGradient.StartPoint=new Point(0,0);artworkGradient.EndPoint=new Point(1,1);artworkGradient.GradientStops.Clear();artworkGradient.GradientStops.Add(new GradientStop(Blend(pane,a,.52),0));artworkGradient.GradientStops.Add(new GradientStop(Blend(pane,a,.14),1));
  WindowChromeTheme.Apply(this);PopupTheme.Apply(this);PopupTheme.ApplyAllOpenWindows(this,surface,ink,a);
  RefreshFilterPills();RefreshLibraryTileVisuals();
 }
 static readonly Dictionary<string,Geometry> GlyphCache=new();
 static Geometry CachedGlyphGeometry(string name){
  if(GlyphCache.TryGetValue(name,out var cached))return cached;
  var data=name switch{
   "sparkles"=>"M12,2 L14,9 21,11 14,13 12,20 10,13 3,11 10,9 Z M21,2 V8 M18,5 H24 M4,17 V23 M1,20 H7",
   "home"=>"M2,10 L12,2 22,10 M5,9 V22 H10 V15 H14 V22 H19 V9",
   "playbox"=>"M2,5 H22 V19 H2 Z M10,8 L16,12 10,16 Z",
   "clock"=>"M12,2 A10,10 0 1 1 11.99,2 M12,6 V12 L16,14",
   "heart"=>"M12,21 C10,19 2,14 2,8 C2,2 9,1 12,6 C15,1 22,2 22,8 C22,14 14,19 12,21 Z",
   "film"=>"M2,4 H22 V20 H2 Z M6,4 V20 M18,4 V20 M2,9 H6 M2,15 H6 M18,9 H22 M18,15 H22",
   "spectrum"=>"M3,10 V14 M7,6 V18 M12,2 V22 M17,6 V18 M21,10 V14",
   "music"=>"M9,18 V5 L21,2 V15 M9,18 A3,2 0 1 1 3,18 A3,2 0 1 1 9,18 M21,15 A3,2 0 1 1 15,15 A3,2 0 1 1 21,15",
   "photo"=>"M2,4 H22 V20 H2 Z M3,18 L9,11 13,15 17,10 22,16 M8,7 A1.5,1.5 0 1 1 7.99,7",
   "list"=>"M7,5 H22 M7,12 H22 M7,19 H22 M2,5 H3 M2,12 H3 M2,19 H3",
   "stack"=>"M5,7 H19 V21 H5 Z M7,4 H17 M9,1 H15",
   "tv"=>"M2,4 H22 V17 H2 Z M8,21 H16 M12,17 V21",
   "grid"=>"M3,3 H10 V10 H3 Z M14,3 H21 V10 H14 Z M3,14 H10 V21 H3 Z M14,14 H21 V21 H14 Z",
   "density"=>"M3,3 H7 V7 H3 Z M10,3 H14 V7 H10 Z M17,3 H21 V7 H17 Z M3,10 H7 V14 H3 Z M10,10 H14 V14 H10 Z M17,10 H21 V14 H17 Z M3,17 H7 V21 H3 Z M10,17 H14 V21 H10 Z M17,17 H21 V21 H17 Z",
   "folder"=>"M2,5 H10 L12,8 H22 V20 H2 Z",
   "search"=>"M10,3 A7,7 0 1 1 9.99,3 M15,15 L22,22",
   "plus"=>"M12,4 V20 M4,12 H20",
   "settings"=>"M9,2 H15 L16,5 19,5 22,10 20,12 22,14 19,19 16,19 15,22 H9 L8,19 5,19 2,14 4,12 2,10 5,5 8,5 Z M12,8 A4,4 0 1 1 11.99,8",
   "general"=>"M4,6 H20 M4,12 H20 M4,18 H20 M9,4 V8 M15,10 V14 M11,16 V20",
   "appearance"=>"M12,3 A9,9 0 1 0 21,12 C21,10 19,9 17.5,9 H16 A2,2 0 0 1 14,7 V6 C14,4 13,3 12,3 Z M7.5,11 A1,1 0 1 1 7.49,11 M10,7.5 A1,1 0 1 1 9.99,7.5 M8.5,15.5 A1,1 0 1 1 8.49,15.5",
   "keyboard"=>"M2,6 H22 V18 H2 Z M6,10 H8 M11,10 H13 M16,10 H18 M7,14 H17",
   "gesture"=>"M4,12 H20 M8,8 L4,12 8,16 M16,8 L20,12 16,16",
   "slideshow"=>"M2,5 H22 V17 H2 Z M8,21 H16 M12,17 V21 M9,9 L15,11 9,13 Z",
   "updates"=>"M20,9 A8,8 0 1 0 20,16 M20,3 V9 H14",
   "debug"=>"M8,8 H16 V16 A4,4 0 0 1 8,16 Z M9,8 V5 M15,8 V5 M4,11 H8 M16,11 H20 M4,15 H8 M16,15 H20",
   "info"=>"M12,2 A10,10 0 1 1 11.99,2 M12,11 V17 M12,7 V8",
   "pencil"=>"M15,4 L20,9 8,21 3,21 3,16 Z M13,6 L18,11",
   "chevronDown"=>"M5,9 L12,16 19,9",
   "sidebar"=>"M2,3 H22 V21 H2 Z M8,3 V21 M4,7 H6 M4,11 H6",
   "refresh"=>"M20,9 A8,8 0 1 0 20,16 M20,3 V9 H14",
   "sort"=>"M7,3 V21 M3,7 L7,3 11,7 M17,21 V3 M13,17 L17,21 21,17",
   "shuffle"=>"M2,5 H5 C11,5 12,19 18,19 H22 M18,15 L22,19 18,23 M2,19 H5 C11,19 12,5 18,5 H22 M18,1 L22,5 18,9",
   "repeat"=>"M20,8 L16,4 M20,8 L16,12 M20,8 H7 A4,4 0 0 0 3,12 M4,16 L8,12 M4,16 L8,20 M4,16 H17 A4,4 0 0 0 21,12",
   "previous"=>"M6,4 V20 M19,4 L8,12 19,20 Z",
   "next"=>"M18,4 V20 M5,4 L16,12 5,20 Z",
   "play"=>"M8,4 L21,12 8,20 Z","pause"=>"M8,5 V19 M16,5 V19",
   "full"=>"M10,10 L3,3 V9 M3,3 H9 M14,14 L21,21 V15 M21,21 H15",
   "unfull"=>"M3,3 L10,10 V4 M10,10 H4 M21,21 L14,14 V20 M14,14 H20",
   "more"=>"M12,2 A10,10 0 1 1 11.99,2 M6.5,12 H7.5 M11.5,12 H12.5 M16.5,12 H17.5",
   "cc"=>"M4,3 H20 Q22,3 22,5 V19 Q22,21 20,21 H4 Q2,21 2,19 V5 Q2,3 4,3 Z M10,9 H6 L5,10 V14 L6,15 H10 M18,9 H14 L13,10 V14 L14,15 H18",
   "aspect"=>"M4,3 H20 Q22,3 22,5 V19 Q22,21 20,21 H4 Q2,21 2,19 V5 Q2,3 4,3 Z M5,10 V6 H10 M14,18 H19 V14",
   "pip"=>"M4,3 H20 Q22,3 22,5 V19 Q22,21 20,21 H4 Q2,21 2,19 V5 Q2,3 4,3 Z M12,12 H18 Q19,12 19,13 V17 Q19,18 18,18 H12 Q11,18 11,17 V13 Q11,12 12,12 Z M5,6 L9,10 V6 M5,10 H9",
   "split"=>"M4,3 H20 Q22,3 22,5 V19 Q22,21 20,21 H4 Q2,21 2,19 V5 Q2,3 4,3 Z M2,12 H22",
   "rectangle"=>"M4,3 H20 Q22,3 22,5 V19 Q22,21 20,21 H4 Q2,21 2,19 V5 Q2,3 4,3 Z",
   "timer"=>"M12,5 A9,9 0 1 1 11.99,5 M9,2 H15 M12,2 V5 M18,5 L20,3 M12,9 V14 L15,16",
   "stop"=>"M5,5 H19 V19 H5 Z",
   "mute"=>"M3,9 H7 L13,4 V20 L7,15 H3 Z M17,9 L22,15 M22,9 L17,15",
   "heartfill"=>"M12,21 C10,19 2,14 2,8 C2,2 9,1 12,6 C15,1 22,2 22,8 C22,14 14,19 12,21 Z",
   "volume"=>"M3,9 H7 L13,4 V20 L7,15 H3 Z M16,8 Q20,12 16,16 M19,5 Q25,12 19,19",
   "cast"=>"M2,5 H22 V17 H16 M2,10 A12,12 0 0 1 14,22 M2,15 A7,7 0 0 1 9,22 M2,20 H3","chevronRight"=>"M9,5 L16,12 9,19","arrowDown"=>"M12,5 V19 M6,13 L12,19 18,13","arrowUp"=>"M12,19 V5 M6,11 L12,5 18,11","check"=>"M5,13 L10,18 19,6","close"=>"M6,6 L18,18 M18,6 L6,18",
   _=>"M4,4 H20 V20 H4 Z"};
  var g=Geometry.Parse(data);g.Freeze();GlyphCache[name]=g;return g;
 }
 internal FrameworkElement Glyph(string name,Brush? brush=null,double size=18,double strokeWidth=1.65){
  var p=new System.Windows.Shapes.Path{Data=CachedGlyphGeometry(name),Stroke=brush??ink,StrokeThickness=strokeWidth,StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round,StrokeLineJoin=PenLineJoin.Round,SnapsToDevicePixels=true,UseLayoutRounding=true,IsHitTestVisible=false};
  if(name is "play" or "stop" or "heartfill")p.Fill=brush??ink;var c=new Canvas{Width=24,Height=24,SnapsToDevicePixels=true,UseLayoutRounding=true};c.Children.Add(p);return new Viewbox{Width=size,Height=size,Stretch=Stretch.Uniform,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,SnapsToDevicePixels=true,UseLayoutRounding=true,IsHitTestVisible=false,Child=c};
 }
 FrameworkElement IconLabel(string name,string label,Brush? brush=null){var row=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};row.Children.Add(Glyph(name,brush,15));row.Children.Add(new TextBlock{Text=I18n.T(label),Foreground=brush??ink,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(8,0,0,0),TextTrimming=TextTrimming.CharacterEllipsis});return row;}
 Button IconButton(string name,string label,Action action){var b=B("",action);b.Content=Glyph(name);b.Width=34;b.Height=34;b.MinWidth=0;b.MinHeight=0;b.Padding=new Thickness(0);b.Margin=new Thickness(1);b.Background=Brushes.Transparent;StyleIconButton(b);b.ToolTip=I18n.T(label);System.Windows.Automation.AutomationProperties.SetName(b,I18n.T(label));return b;}
 static readonly Lazy<ControlTemplate> MacSliderTemplate=new(()=>(ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
  <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Slider">
   <Grid Margin="2,0"><Track x:Name="PART_Track" Orientation="Horizontal" Minimum="{TemplateBinding Minimum}" Maximum="{TemplateBinding Maximum}" Value="{Binding Value,RelativeSource={RelativeSource TemplatedParent},Mode=TwoWay}">
    <Track.DecreaseRepeatButton><RepeatButton Command="Slider.DecreaseLarge" Focusable="False" Background="{TemplateBinding Foreground}"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Grid Background="Transparent"><Border Height="4" CornerRadius="2" Background="{TemplateBinding Background}" VerticalAlignment="Center"/></Grid></ControlTemplate></RepeatButton.Template></RepeatButton></Track.DecreaseRepeatButton>
    <Track.IncreaseRepeatButton><RepeatButton Command="Slider.IncreaseLarge" Focusable="False" Background="{TemplateBinding Background}"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Grid Background="Transparent"><Border Height="4" CornerRadius="2" Background="{TemplateBinding Background}" VerticalAlignment="Center"/></Grid></ControlTemplate></RepeatButton.Template></RepeatButton></Track.IncreaseRepeatButton>
    <Track.Thumb><Thumb x:Name="SliderThumb" Width="13" Height="13" Focusable="False" Cursor="Hand"><Thumb.Template><ControlTemplate TargetType="Thumb"><Ellipse x:Name="Dot" Fill="#ECECF2" Stroke="#33000000" StrokeThickness="1"/><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Dot" Property="Fill" Value="White"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
   </Track></Grid>
   <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".45"/></Trigger></ControlTemplate.Triggers>
  </ControlTemplate>
  """));
 void StyleMacSlider(Slider slider){
  slider.Foreground=accent;slider.Background=outline;slider.Height=20;slider.VerticalAlignment=VerticalAlignment.Center;slider.IsMoveToPointEnabled=true;
  slider.Template=MacSliderTemplate.Value;
 }
 void ThinScroll(FrameworkElement target){var thumb=new SolidColorBrush(outline.Color);thumb.Freeze();target.Resources[typeof(ScrollBar)]=PopupTheme.ScrollStyle(thumb);}
 readonly SpectrumReader spectrumReader=new();readonly SpectrumView compactSpectrum=new(){Height=56},fullSpectrum=new(),rimSpectrum=new(){Rim=true};readonly TranslateTransform spectrumShift=new();readonly Grid coverBackdrop=new(){ClipToBounds=true,IsHitTestVisible=false};readonly WImage previousBackdrop=new(){Stretch=Stretch.UniformToFill},nextBackdrop=new(){Stretch=Stretch.UniformToFill};ImageSource? backdropSource;TimeSpan lastSpectrumFrame;long lastSpectrumSample;
 readonly Grid playbackLayout=new();readonly DispatcherTimer videoIdleTimer=new(){Interval=TimeSpan.FromMilliseconds(100)};readonly Border fullscreenToolbar=new();readonly Slider fullscreenSeek=new(){Minimum=0,Maximum=1};readonly TextBlock fullscreenClock=new(),fullscreenTitle=new();readonly Button fullscreenPlay=new();bool fullscreenUpdating,fullscreenVisible;DateTime fullscreenActivity;Point fullscreenMouse;Grid? windowRoot;bool videoFocus;GridLength priorSide;WindowState priorWindowState;WindowStyle priorWindowStyle;string videoSizing="fit";readonly ColumnDefinition lyricColumn=new(){Width=new GridLength(.9,GridUnitType.Star)};readonly Border lyricCard=new();readonly TextBlock lyricEmpty=new(),miniTitle=new(),miniArtist=new();readonly WImage miniCover=new(){Width=48,Height=48,Stretch=Stretch.UniformToFill};readonly FrameworkElement coverFallback=new Viewbox{Width=76,Height=76,Stretch=Stretch.Uniform,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,SnapsToDevicePixels=true,UseLayoutRounding=true,IsHitTestVisible=false,Child=new Canvas{Width=24,Height=24,SnapsToDevicePixels=true,UseLayoutRounding=true,Children={new System.Windows.Shapes.Path{Data=CachedGlyphGeometry("music"),Stroke=Brushes.White,StrokeThickness=1.65,StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round,StrokeLineJoin=PenLineJoin.Round,SnapsToDevicePixels=true,UseLayoutRounding=true,IsHitTestVisible=false}}}};readonly Button transportPlay=new();readonly Dictionary<string,Button> navButtons=new();bool lyricsShown=true,lyricsExpanded;double? pendingSeek,pausedMusicSeek;DateTime seekUntil;DispatcherTimer? seekFadeTimer;double seekGain=1,fadeStartGain=1;double? fadeRequested;int fadePhase,completedSeekFades;long fadeStart;const double SeekFadeOutMs=240,SeekFadeInMs=360;long? smokeSeekBefore;DateTime smokeLastTrace=DateTime.MinValue;bool autoSubtitleAttempted,localSubtitleLoaded;readonly List<Subtitle> onlineSubtitleResults=new();readonly StackPanel videoSubtitleActions=new(){Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Center};string plainLyrics="";
 readonly VideoView video=new();readonly WImage image=new(){Stretch=Stretch.Uniform};readonly WImage cover=new(){Width=280,Height=280,Stretch=Stretch.Uniform};
 readonly TextBlock headline=new(){FontSize=27,FontWeight=FontWeights.SemiBold,TextWrapping=TextWrapping.Wrap},status=new(){Text=I18n.T("Ready to play")},artistLabel=new(){Foreground=Brushes.Silver},time=new(),count=new();
 readonly ListBox entries=new(),lyricList=new(); readonly StackPanel mediaTools=new(){Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};ScrollViewer? filtersScrollBar;readonly TextBlock selectionCount=new(),folderCaption=new();readonly Button openSelected=new(),clearSelected=new();readonly Dictionary<string,(Button Button,string GlyphName,string Label)> filterButtons=new();readonly HashSet<string> chosenIds=new();List<Entry> filteredMedia=new();string mediaFilter="All media",folderFilter="",sortMedia="Name",currentMode="empty";bool sortDescending,gridMedia=true,libraryViewDirty;int mediaLimit=2000;string? selectedMediaLocation;readonly Button loadMore=new();readonly Dictionary<string,(long size,DateTime date)> fileFacts=new();readonly TextBox search=new();readonly Slider seek=new(){Minimum=0,Maximum=1},volume=new(){Minimum=0,Maximum=100,Value=80,Width=90};
 SmoothScrollBehavior? librarySmoothScroll,lyricSmoothScroll;
 readonly Border mediaBrowser=new(){Height=0,ClipToBounds=true};readonly TextBlock mediaBrowserTitle=new(){FontSize=18,FontWeight=FontWeights.SemiBold,Margin=new Thickness(12,8,12,6)};readonly DockPanel mainLayout=new();bool expandedPlayer;bool browserOpen;readonly Grid screen=new();readonly StackPanel music=new(),empty=new();readonly ColumnDefinition sideCol=new(){Width=new GridLength(218)};
 readonly DispatcherTimer ticker=new(){Interval=TimeSpan.FromMilliseconds(250)};
 public MainWindow(string[] args){
  LibraryRowHost.ActiveHost=this;
  I18n.Set(prefs.UiLanguage);sortMedia=prefs.LibrarySort;sortDescending=prefs.LibrarySortDescending;shuffle=prefs.Shuffle;gridMedia=prefs.GridMedia;lyricsShown=prefs.LyricsShown;lyricsExpanded=prefs.LyricsExpanded;volume.Value=Math.Clamp(prefs.Volume,0,100);status.Text=I18n.T("Ready to play");
  Topmost=prefs.AlwaysOnTop;Title="Open Media Player";Icon=LoadWindowIcon();Width=1080;Height=700;MinWidth=900;MinHeight=600;FontFamily=new FontFamily("Segoe UI");FontSize=13;Background=surface;Foreground=ink;ApplyTheme();history.AddRange(prefs.History);queue.AddRange(prefs.StreamSources.SelectMany(x=>x.Entries).DistinctBy(x=>x.Location));WindowStartupLocation=WindowStartupLocation.CenterScreen;AllowDrop=true;
  // Bind the native video HWND only for video playback; audio never owns it.
  player=new MediaPlayer(engine);player.Volume=(int)volume.Value;
  player.EndReached+=(_,_)=>{long generation=Interlocked.Read(ref playbackGeneration);Dispatcher.BeginInvoke(new Action(()=>{if(generation==Interlocked.Read(ref playbackGeneration)&&!closing&&!userPausedPlayback&&player.State==VLCState.Ended)HandlePlaybackEnd();}));};
  var root=new Grid{ClipToBounds=true,Background=windowBackdrop};windowRoot=root;root.RowDefinitions.Add(new RowDefinition{Height=new GridLength(54)});root.RowDefinitions.Add(new RowDefinition{Height=new GridLength(1,GridUnitType.Star)});root.RowDefinitions.Add(new RowDefinition{Height=new GridLength(98)});root.RowDefinitions.Add(new RowDefinition{Height=new GridLength(18)});Content=root;
  BuildCoverBackdrop();Grid.SetRowSpan(coverBackdrop,4);root.Children.Add(coverBackdrop);
  var top=new DockPanel{Background=Brushes.Transparent,Margin=new Thickness(0)};Grid.SetRow(top,0);root.Children.Add(top);
  var topActions=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,12,0)};DockPanel.SetDock(topActions,Dock.Right);top.Children.Add(topActions);
  var open=B("Open media",OpenFiles);open.Content=IconLabel("plus","Open media");open.Height=34;open.MinHeight=0;open.Padding=new Thickness(12,0,12,0);open.Margin=new Thickness(0,0,6,0);open.BorderBrush=outline;open.BorderThickness=new Thickness(1);topActions.Children.Add(open);
  topActions.Children.Add(IconButton("settings","Settings",Settings));topActions.Children.Add(IconButton("sidebar","Toggle library",()=>sideCol.Width=sideCol.Width.Value==0?new GridLength(218):new GridLength(0)));
  var recommendation= B("What to watch today?",ShowRecommendationPanel);recommendation.Content=IconLabel("sparkles","What to watch today?");recommendation.Height=34;recommendation.MinHeight=0;recommendation.Padding=new Thickness(10,0,10,0);recommendation.Margin=new Thickness(0,0,8,0);recommendation.Background=softAccent;recommendation.VerticalAlignment=VerticalAlignment.Center;recommendation.Visibility=prefs.ShowRecommendations?Visibility.Visible:Visibility.Collapsed;recommendationControl=recommendation;
  var searchBox=new Border{Background=softAccent,BorderBrush=outline,BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(10),Height=34,Margin=new Thickness(12,10,8,10),Padding=new Thickness(10,0,10,0),Width=340,MaxWidth=420,HorizontalAlignment=HorizontalAlignment.Left};var searchRow=new DockPanel();searchBox.Child=searchRow;var magnifier=Glyph("search",mutedInk,14);magnifier.Margin=new Thickness(0,0,7,0);DockPanel.SetDock(magnifier,Dock.Left);searchRow.Children.Add(magnifier);
  search.Focusable=false;search.IsTabStop=false;searchBox.PreviewMouseLeftButtonDown+=(_,_)=>{search.Focusable=true;search.Focus();};search.LostKeyboardFocus+=(_,_)=>search.Focusable=false;search.Padding=new Thickness(0);search.VerticalContentAlignment=VerticalAlignment.Center;search.Background=Brushes.Transparent;search.Foreground=ink;search.CaretBrush=ink;search.BorderThickness=new Thickness(0);search.ToolTip=I18n.T("Search library");var searchHint=new TextBlock{Text=I18n.T("Search library"),Foreground=mutedInk,VerticalAlignment=VerticalAlignment.Center,IsHitTestVisible=false};var searchField=new Grid();searchField.Children.Add(search);searchField.Children.Add(searchHint);search.GotKeyboardFocus+=(_,_)=>searchHint.Visibility=Visibility.Collapsed;search.LostKeyboardFocus+=(_,_)=>searchHint.Visibility=string.IsNullOrEmpty(search.Text)?Visibility.Visible:Visibility.Collapsed;search.TextChanged+=(_,_)=>{chosenIds.Clear();mediaLimit=2000;if(!string.IsNullOrWhiteSpace(search.Text)&&section!="IPTV / Streams"&&(section!="Home"||expandedPlayer||mediaFilter!="All media"||folderFilter.Length>0||sourceScope.Length>0)){ChangeSection("Home");}else Render();};searchRow.Children.Add(searchField);DockPanel.SetDock(searchBox,Dock.Left);top.Children.Add(searchBox);DockPanel.SetDock(recommendation,Dock.Left);top.Children.Add(recommendation);top.Children.Add(new Border{IsHitTestVisible=false});
  status.TextTrimming=TextTrimming.CharacterEllipsis;status.VerticalAlignment=VerticalAlignment.Center;status.FontSize=10.5;status.Foreground=mutedInk;status.Opacity=.72;var footer=new Border{Background=Brushes.Transparent,Padding=new Thickness(14,0,14,2),Child=status};Grid.SetRow(footer,3);root.Children.Add(footer);
  var bottom=BuildTransport();mainTransport=bottom;Grid.SetRow(bottom,2);root.Children.Add(bottom);root.SizeChanged+=(_,_)=>QueueTransportScale();DpiChanged+=(_,_)=>QueueTransportScale();root.PreviewMouseMove+=(_,_)=>{if(fullscreen)WakeMusicToolbar();};musicIdleTimer.Tick+=(_,_)=>{if(!fullscreen)return;var point=System.Windows.Input.Mouse.GetPosition(root);if(point!=musicLastMouse){musicLastMouse=point;WakeMusicToolbar();}if(mainTransport?.IsMouseOver==true||!player.IsPlaying)WakeMusicToolbar();else if(musicToolbarVisible&&(DateTime.UtcNow-musicActivity).TotalSeconds>=2.5)SetMusicToolbar(false);};
  var grid=new Grid{ClipToBounds=true};grid.ColumnDefinitions.Add(sideCol);grid.ColumnDefinitions.Add(new(){Width=new GridLength(1,GridUnitType.Star)});Grid.SetRow(grid,1);root.Children.Add(grid);
  var sideHost=new Border{Background=sidebarFill,BorderBrush=outline,BorderThickness=new Thickness(0,0,1,0)};grid.Children.Add(sideHost);
  var side=new DockPanel();sideHost.Child=side;
  var nav=new StackPanel{Margin=new Thickness(12,10,12,10)};
  nav.Children.Add(new TextBlock{Text=string.Join(" ",I18n.T("LIBRARY").ToCharArray()),FontSize=10,FontWeight=FontWeights.SemiBold,Foreground=mutedInk,Margin=new Thickness(8,6,0,8)});
  var navIcons=new[]{"home","playbox","clock","heart","film","music","photo","list","tv"};
  for(int n=0;n<sections.Length;n++){var label=sections[n];var button=B(label,()=>ChangeSection(label));button.Content=IconLabel(navIcons[n],label);button.Background=Brushes.Transparent;button.HorizontalContentAlignment=HorizontalAlignment.Left;button.Height=36;button.MinHeight=0;button.Margin=new Thickness(0,1.5,0,1.5);button.Padding=new Thickness(10,0,10,0);StyleNavButton(button);navButtons[label]=button;nav.Children.Add(button);}
  count.Margin=new Thickness(14,6,14,10);count.FontSize=11;count.Foreground=mutedInk;count.TextTrimming=TextTrimming.CharacterEllipsis;DockPanel.SetDock(count,Dock.Bottom);side.Children.Add(count);var navScroll=new ScrollViewer{Content=nav,VerticalScrollBarVisibility=ScrollBarVisibility.Hidden,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};SmoothScrollBehavior.Attach(navScroll,()=>EffectsEnabled);side.Children.Add(navScroll);
  ConfigureLibraryEntries();
  var main=mainLayout;Grid.SetColumn(main,1);grid.Children.Add(main);
  BuildMediaBrowser();main.SizeChanged+=(_,_)=>{if(browserOpen)ResizeBrowser(false);};
  main.Children.Add(screen);
  fullSpectrum.VerticalAlignment=VerticalAlignment.Bottom;fullSpectrum.RenderTransform=spectrumShift;fullSpectrum.Visibility=Visibility.Collapsed;screen.Children.Add(fullSpectrum);screen.SizeChanged+=(_,_)=>QueueTransportScale();
  playbackLayout.Margin=new Thickness(14);playbackLayout.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star)});playbackLayout.ColumnDefinitions.Add(lyricColumn);
  var visual=new Grid{ClipToBounds=true};var videoDock=new DockPanel();DockPanel.SetDock(videoSubtitleActions,Dock.Bottom);videoSubtitleActions.Children.Add(B("Subtitles",SubtitleWindow));videoSubtitleActions.Children.Add(B("Import subtitles",ImportSubtitle));
  var sizing=new ComboBox{Width=130,Margin=new Thickness(4),ItemsSource=new[]{"Fit video","Fill video","Stretch video"}.Select((name,i)=>new KeyValuePair<string,string>(new[]{"fit","fill","stretch"}[i],I18n.T(name))),DisplayMemberPath="Value",SelectedValuePath="Key",SelectedValue=videoSizing,ToolTip=I18n.T("Video sizing")};sizing.SelectionChanged+=(_,_)=>{if(sizing.SelectedValue is string mode){videoSizing=mode;ApplyVideoSizing();}};videoSubtitleActions.Children.Add(sizing);
  var pipButton=IconButton("pip","Picture in picture",TogglePiP);videoSubtitleActions.Children.Add(pipButton);var videoFull=IconButton("full","Video fullscreen",ToggleVideoFullscreen);videoSubtitleActions.Children.Add(videoFull);video.SizeChanged+=(_,_)=>ApplyVideoSizing();videoDock.Children.Add(videoSubtitleActions);videoDock.Children.Add(video);BuildFullscreenToolbar();visual.Children.Add(videoDock);visual.Children.Add(musicFaces);musicFaces.Children.Add(music);musicFaces.Children.Add(trackListFace);trackListFace.Visibility=Visibility.Collapsed;playbackLayout.Children.Add(visual);
  BuildLyrics();Grid.SetColumn(lyricCard,1);playbackLayout.Children.Add(lyricCard);screen.Children.Add(playbackLayout);screen.Children.Add(image);BuildPhotoFilmstrip();screen.ClipToBounds=true;ConfigurePhotoGestures();ConfigureSwipeGestures();screen.Children.Add(empty);screen.Children.Add(mediaBrowser);
  empty.VerticalAlignment=VerticalAlignment.Center;empty.HorizontalAlignment=HorizontalAlignment.Center;empty.Children.Add(new Border{Width=76,Height=76,CornerRadius=new CornerRadius(22),Background=softAccent,Margin=new Thickness(0,0,0,14),Child=Glyph("play",accent,30,1.6)});empty.Children.Add(new TextBlock{Text=I18n.T("Ready to play."),FontSize=30,FontWeight=FontWeights.SemiBold,HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(0,0,0,6)});empty.Children.Add(new TextBlock{Text=I18n.T("Your media, without the clutter."),Foreground=mutedInk,HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(0,0,0,16)});var emptyActions=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Center};var emptyOpen=B("Open media",OpenFiles);emptyOpen.Background=accent;emptyOpen.Foreground=accentInk;emptyOpen.FontWeight=FontWeights.SemiBold;emptyActions.Children.Add(emptyOpen);emptyActions.Children.Add(B("Open network stream",OpenUrl));empty.Children.Add(emptyActions);
  BuildMusic();
  CompositionTarget.Rendering+=SpectrumFrame;
  Mode("empty");ticker.Tick+=(_,_)=>Refresh();ticker.Start();scanTicker.Tick+=(_,_)=>{if(prefs.AutoRefresh&&Environment.GetEnvironmentVariable("CI")!="true"&&scan?.IsCancellationRequested!=false)_=Scan();};scanTicker.Start();Render();
  Drop+=(_,e)=>{if(e.Data.GetData(System.Windows.DataFormats.FileDrop) is string[] paths)_=AddFiles(paths);};DragOver+=(_,e)=>{e.Effects=DragDropEffects.Copy;e.Handled=true;};
  TaskbarItemInfo=new TaskbarItemInfo();ConfigureQuickControls();
   PreviewKeyDown+=RouteKey;
   PreviewMouseDown+=(_,e)=>{if(search.IsKeyboardFocusWithin&&!searchBox.IsMouseOver){search.Focusable=false;System.Windows.Input.Keyboard.ClearFocus();}};
   Deactivated+=(_,_)=>{search.Focusable=false;};
  SourceInitialized+=(_,_)=>{if(PresentationSource.FromVisual(this) is HwndSource source)source.AddHook(MediaWindowMessage);};
  Deactivated+=(_,_)=>{if(prefs.AutoPiP&&castName.Length==0&&IsLoaded&&IsVisible&&!videoFocus&&currentMode=="video"&&player.IsPlaying&&pipWindow==null&&DateTime.UtcNow>=pipCooldown&&Application.Current.Windows.OfType<Window>().Count(x=>x.IsVisible)==1)Dispatcher.BeginInvoke(new Action(()=>{if(!IsActive&&!closing&&pipWindow==null)OpenPiP(true);}));};
  Activated+=(_,_)=>{if(pipAutomatic&&pipWindow!=null)ClosePiP();};
  Loaded+=(_,_)=>{if(Environment.GetEnvironmentVariable("CI")!="true"){bool atLogin=args.Any(a=>a.Equals("--at-login",StringComparison.OrdinalIgnoreCase));var openArgs=args.Where(a=>!a.Equals("--at-login",StringComparison.OrdinalIgnoreCase)).ToArray();RestoreWindowPlacement();if(atLogin&&prefs.HideWindowAtLogin)WindowState=WindowState.Minimized;if(prefs.Folders==null){prefs.Folders=DefaultFolders();prefs.Save();}_=RestoreLibraryIndex();RestoreLanTvIfEnabled();if(openArgs.Length>0)_=OpenExternalFiles(openArgs);else {RestoreSession();RestoreLibraryView();}if(!prefs.DefaultPromptShown&&!IsTemporaryPreview()&&!atLogin){prefs.DefaultPromptShown=true;prefs.Save();ShowDefaultGroupDialog();}}else if(Environment.GetEnvironmentVariable("MEDIA_SMOKE_FILE") is string fixture){
   if(Environment.GetEnvironmentVariable("OMP_LAYOUT_REPORT") is string layoutPath){
    if(Environment.GetEnvironmentVariable("OMP_LIBRARY_FIXTURE") is string folder){library.AddRange(Library.Scan(new[]{folder}));Render();}
    Dispatcher.BeginInvoke(DispatcherPriority.ContextIdle,new Action(async ()=>{try{
      await Task.Delay(1200);
      root.UpdateLayout();
      bool captureScreenshots=Environment.GetEnvironmentVariable("OMP_SCREENSHOTS")=="1";
      void CaptureHome(string filename){
       if(!captureScreenshots)return;
       SmokeTrace("capture start: "+filename);
       var frame=new RenderTargetBitmap((int)Math.Ceiling(root.ActualWidth),(int)Math.Ceiling(root.ActualHeight),96,96,PixelFormats.Pbgra32);frame.Render(root);
       var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(frame));using(var output=File.Create(Path.Combine(Path.GetDirectoryName(layoutPath)!,filename)))png.Save(output);
       SmokeTrace("capture done: "+filename);
      }
      CaptureHome("home-win.png");
      search.Text="nbtm";if(!filteredMedia.Any(e=>e.Name.Contains("Những bức tranh màu")))throw new Exception("GUI initial search failed");
      search.Text="nbmt";if(!filteredMedia.Any(e=>e.Name.Contains("Những bức tranh màu")))throw new Exception("GUI typo search failed");
      search.Text="zzzzzz";if(filteredMedia.Count!=0)throw new Exception("GUI unrelated search failed");
      search.Clear();
      // A genuinely deleted file is pruned, but an unavailable folder is preserved.
      var fixtureRoot=Environment.GetEnvironmentVariable("OMP_LIBRARY_FIXTURE")!;
      var deletedPath=Path.Combine(fixtureRoot,"Deleted fixture.wav");
      var musicFixture=library.First(x=>x.Kind=="Music");
      File.Copy(musicFixture.Uri.LocalPath,deletedPath,true);
      var deleted=Entry.From(new Uri(deletedPath));
      var unavailable=Entry.From(new Uri(Path.Combine(fixtureRoot,"Unavailable directory","Missing.wav")));
      library.Add(deleted);queue.Add(deleted);prefs.Favorites.Add(deleted.Location);
      File.Delete(deletedPath);
      if(!ConfirmedMissing(deleted)||ConfirmedMissing(unavailable)||ConfirmedMissing(musicFixture))throw new Exception("Confirmed missing media policy");
      if(!SkipMissingLocal(deleted)||library.Any(e=>e.Location==deleted.Location)||queue.Any(e=>e.Location==deleted.Location)||prefs.Favorites.Contains(deleted.Location))throw new Exception("Deleted media cleanup failed");
      if(library.FirstOrDefault(x=>x.Kind=="Photos") is Entry samplePhoto){
       PlayNow(samplePhoto);for(int i=0;i<120&&image.Source==null;i++)await Task.Delay(25);root.UpdateLayout();
       if(currentMode!="photo"||image.Source==null)throw new Exception("GUI photo decode failed");
       SetPhotoZoom(20);if(photoScale.ScaleX!=10)throw new Exception("GUI photo zoom limit failed");
       ResetPhotoView();if(photoScale.ScaleX!=1||photoRotation.Angle!=0)throw new Exception("GUI photo reset failed");
       CaptureHome("photo-win.png");Stop();ChangeSection("Home");
      }else throw new Exception("Photo fixture missing");
      File.WriteAllText(Path.Combine(Path.GetDirectoryName(layoutPath)!,"library-ui-win.json"),JsonSerializer.Serialize(new{initialSearch=true,typoSearch=true,unrelatedSearch=true,photoDecode=true,photoZoom=true,photoReset=true,deletedMediaCleanup=true,unavailableMediaPreserved=true}));
      if(library.FirstOrDefault(x=>x.Kind=="Music") is Entry sampleSong){
       Console.WriteLine("SMOKE: music start");PlayNow(sampleSong);await Task.Delay(400);Console.WriteLine("SMOKE: music capture");root.UpdateLayout();CaptureHome("music-win.png");Console.WriteLine("SMOKE: music captured");
       bool originalEnabled=prefs.SpectrumEnabled,originalLyrics=lyricsShown;int originalStyle=prefs.SpectrumStyle;
       try{
        prefs.SpectrumEnabled=true;prefs.SpectrumStyle=0;lyricsShown=true;UpdateLyricsVisibility();
        if(compactSpectrum.Visibility!=Visibility.Visible||fullSpectrum.Visibility!=Visibility.Collapsed||rimSpectrum.Visibility!=Visibility.Collapsed)throw new Exception("Compact spectrum layout failed");
        lyricsShown=false;UpdateLyricsVisibility();
        if(compactSpectrum.Visibility!=Visibility.Collapsed)throw new Exception("Spectrum not hidden with lyrics");
        Console.WriteLine("SMOKE: music fullscreen enter");lyricsShown=true;UpdateLyricsVisibility();FullScreen();root.UpdateLayout();
        if(!fullscreen||fullSpectrum.Visibility!=Visibility.Visible||compactSpectrum.Visibility!=Visibility.Collapsed)throw new Exception("Fullscreen spectrum layout failed");
        SetMusicToolbar(false);if(mainTransport!.IsHitTestVisible)throw new Exception("Hidden toolbar remains interactive");
        SetMusicToolbar(true);if(!mainTransport.IsHitTestVisible)throw new Exception("Toolbar did not restore");
        Console.WriteLine("SMOKE: music fullscreen capture");await Dispatcher.InvokeAsync(()=>root.UpdateLayout(),DispatcherPriority.ApplicationIdle);CaptureHome("music-fullscreen-win.png");Console.WriteLine("SMOKE: music fullscreen exit");FullScreen();await Dispatcher.InvokeAsync(()=>root.UpdateLayout(),DispatcherPriority.ApplicationIdle);
        if(fullscreen||compactSpectrum.Visibility!=Visibility.Visible)throw new Exception("Fullscreen restoration failed");
        File.WriteAllText(Path.Combine(Path.GetDirectoryName(layoutPath)!,"music-ui-win.json"),JsonSerializer.Serialize(new{compactSpectrum=true,lyricsToggle=true,fullscreenSpectrum=true,toolbarHideRestore=true,fullscreenRestore=true}));
       }finally{if(fullscreen)ExitMusicFullscreen();prefs.SpectrumEnabled=originalEnabled;prefs.SpectrumStyle=originalStyle;lyricsShown=originalLyrics;UpdateLyricsVisibility();}
       Console.WriteLine("SMOKE: music layout complete");
       // Exercise real VLC transport on two local tracks without transition delays.
       var tracks=library.Where(e=>e.Kind=="Music").Take(2).ToList();
       if(tracks.Count!=2)throw new Exception("Two music fixtures required");
       bool previousEffects=prefs.DisableEffects,previousShuffle=shuffle;var previousRepeat=prefs.RepeatMode;
       try{
        Console.WriteLine("SMOKE: transport mode controls");prefs.DisableEffects=true;shuffle=false;prefs.RepeatMode=RepeatMode.Off;RefreshShuffleButtons();RefreshRepeatButtons();
        bool ModeActive(Button button)=>button.Content is Grid g&&g.Children.Count>0&&g.Children[0] is Viewbox{Child:Canvas{Children.Count:>0} c}&&c.Children[0] is System.Windows.Shapes.Path p&&ReferenceEquals(p.Stroke,accent)&&Math.Abs(p.StrokeThickness-1.98)<.001&&ReferenceEquals(button.Background,Brushes.Transparent);
        bool ModeOne(Button button)=>button.Content is Grid g&&g.Children.Count==2&&g.Children[1] is TextBlock t&&t.Text=="1";
        if(shuffleButtons.Count==0||repeatButtons.Count==0||shuffleButtons.Any(ModeActive)||repeatButtons.Any(ModeActive))throw new Exception("Mode off appearance");
        shuffleButtons[0].RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if(!shuffle||shuffleButtons.Any(b=>!ModeActive(b)))throw new Exception("Shuffle selected appearance");
        repeatButtons[0].RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if(prefs.RepeatMode!=RepeatMode.All||repeatButtons.Any(b=>!ModeActive(b)||ModeOne(b)))throw new Exception("Repeat all appearance");
        repeatButtons[0].RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if(prefs.RepeatMode!=RepeatMode.One||repeatButtons.Any(b=>!ModeActive(b)||!ModeOne(b)))throw new Exception("Repeat one appearance");
        Console.WriteLine("SMOKE: transport modes capture");root.UpdateLayout();CaptureHome("transport-modes-win.png");Console.WriteLine("SMOKE: transport modes captured");
        repeatButtons[0].RaiseEvent(new RoutedEventArgs(Button.ClickEvent));shuffleButtons[0].RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if(shuffle||prefs.RepeatMode!=RepeatMode.Off||shuffleButtons.Any(ModeActive)||repeatButtons.Any(ModeActive))throw new Exception("Mode reset appearance");
        Console.WriteLine("SMOKE: transport restart first track");SetPlaybackList(tracks,tracks[0]);Play(tracks[0]);
        async Task WaitPlaying(Entry expected){
         var until=DateTime.UtcNow.AddSeconds(5);
         while(DateTime.UtcNow<until){if(current?.Location==expected.Location&&player.IsPlaying)return;await Task.Delay(50);}
         throw new Exception("VLC transport did not play "+expected.Name);
        }
        await WaitPlaying(tracks[0]);Console.WriteLine("SMOKE: transport first track running; search");
        search.Text="nbtm";if(!browserOpen||section!="Home"||current?.Location!=tracks[0].Location)throw new Exception("Search while playing failed");
        var foundSong=filteredMedia.First(e=>e.Name.Contains("Những bức tranh màu"));
        await OpenChosen(foundSong);await WaitPlaying(foundSong);
        var expectedNext=NavigationList().FirstOrDefault(e=>e.Location!=foundSong.Location);
        if(expectedNext==null||NavigationList().Count<2||search.Text.Length!=0)throw new Exception("Search restricted playback context");
        NextCore(true);await WaitPlaying(expectedNext);
        SetPlaybackList(tracks,tracks[0]);Play(tracks[0]);await WaitPlaying(tracks[0]);
        Console.WriteLine("SMOKE: transport next");Next();await WaitPlaying(tracks[1]);Console.WriteLine("SMOKE: transport previous");Previous();await WaitPlaying(tracks[0]);
        Console.WriteLine("SMOKE: transport pause requested");Toggle();Console.WriteLine("SMOKE: transport pause returned");var pauseUntil=DateTime.UtcNow.AddSeconds(3);
        while(player.IsPlaying&&DateTime.UtcNow<pauseUntil)await Task.Delay(50);
        if(player.IsPlaying||!userPausedPlayback)throw new Exception("Pause regression");
        Console.WriteLine("SMOKE: transport resume requested");Toggle();await WaitPlaying(tracks[0]);Console.WriteLine("SMOKE: transport resume completed");
        File.WriteAllText(Path.Combine(Path.GetDirectoryName(layoutPath)!,"transport-ui-win.json"),JsonSerializer.Serialize(new{next=true,previous=true,pause=true,resume=true,modeAppearance=true}));
       }finally{prefs.DisableEffects=previousEffects;shuffle=previousShuffle;prefs.RepeatMode=previousRepeat;RefreshShuffleButtons();RefreshRepeatButtons();}
       Console.WriteLine("SMOKE: transport stop");Stop();ChangeSection("Home");Console.WriteLine("SMOKE: song editor");EditSong(sampleSong);Console.WriteLine("SMOKE: song editor completed");
      }else throw new Exception("Music fixture missing");
      if(!captureScreenshots){
       // The inexpensive native smoke still exercises every settings page in the
       // normal build, even when the full screenshot matrix is disabled.
       themeAuditDialogPath=Path.Combine(Path.GetDirectoryName(layoutPath)!,"settings-native-smoke.png");
       try{SmokeTrace("settings pages smoke begin");Settings();if(!File.Exists(themeAuditDialogPath))throw new Exception("Settings capture missing");SmokeTrace("settings pages smoke complete");}
       finally{themeAuditDialogPath=null;}
      }
      if(captureScreenshots){
      var originalTheme=prefs.Theme;
      var themeDir=Path.Combine(Path.GetDirectoryName(layoutPath)!,"theme-audit-win");Directory.CreateDirectory(themeDir);
      var themeReport=new List<object>();
      try{
       foreach(var theme in new[]{"Graphite Purple","Midnight Blue","Pure Black","Light Minimal","Forest Green"}){
        SmokeTrace("theme begin: "+theme);prefs.Theme=theme;ApplyTheme();
        string key=theme.ToLowerInvariant().Replace(' ','-');
        double a=RelativeLuminance(accent.Color),fg=RelativeLuminance(accentInk.Color);
        if((Math.Max(a,fg)+.05)/(Math.Min(a,fg)+.05)<4.5)throw new Exception("Accent contrast regression: "+theme);
        foreach(var view in sections.Where(x=>x!="Now playing")){
         ChangeSection(view);await Dispatcher.InvokeAsync(()=>root.UpdateLayout(),DispatcherPriority.ApplicationIdle);
         var filename=key+"-"+Array.IndexOf(sections,view)+".png";CaptureHome(Path.Combine("theme-audit-win",filename));themeReport.Add(new{theme,view,filename});
        }
        if(library.FirstOrDefault(x=>x.Kind=="Music") is Entry themeSong){
         PlayNow(themeSong);await Task.Delay(250);if(cover.Source==null&&library.FirstOrDefault(x=>x.Kind=="Photos") is Entry fixtureArt)cover.Source=Bitmap(File.ReadAllBytes(fixtureArt.Uri.LocalPath));UpdateCoverBackdrop();root.UpdateLayout();
         var filename=key+"-music-player.png";CaptureHome(Path.Combine("theme-audit-win",filename));themeReport.Add(new{theme,view="Music player",filename});Stop();
        }
        if(library.FirstOrDefault(x=>x.Kind=="Photos") is Entry themePhoto){
         PlayNow(themePhoto);root.UpdateLayout();
         var filename=key+"-photo-player.png";CaptureHome(Path.Combine("theme-audit-win",filename));themeReport.Add(new{theme,view="Photo player",filename});Stop();
        }
        ChangeSection("Home");
        var settingsFile=key+"-settings.png";themeAuditDialogPath=Path.Combine(themeDir,settingsFile);
        try{SmokeTrace("settings begin: "+theme);Settings();if(!File.Exists(themeAuditDialogPath))throw new Exception("Settings screenshot not captured: "+theme);SmokeTrace("settings done: "+theme);}
        finally{themeAuditDialogPath=null;}
        themeReport.Add(new{theme,view="Settings",filename=settingsFile});
       }
       SmokeTrace("theme matrix complete");File.WriteAllText(Path.Combine(themeDir,"report.json"),JsonSerializer.Serialize(themeReport));
       prefs.Theme="Midnight Blue";ApplyTheme();ChangeSection("Home");root.UpdateLayout();CaptureHome("home-win-midnight.png");
      }finally{themeAuditDialogPath=null;prefs.Theme=originalTheme;ApplyTheme();ChangeSection("Home");}
      }
      Width=MinWidth;Height=MinHeight;await Task.Delay(250);root.UpdateLayout();
      var rects=new Dictionary<string,double[]>();
      void Probe(string name,FrameworkElement el){var bounds=el.TransformToVisual(root).TransformBounds(new Rect(0,0,el.ActualWidth,el.ActualHeight));rects[name]=new[]{bounds.X,bounds.Y,bounds.Width,bounds.Height};}
      Probe("viewport",root);Probe("header",top);Probe("transport",bottom);Probe("timeline",seek);Probe("status",footer);
      File.WriteAllText(layoutPath,JsonSerializer.Serialize(rects));
      if(captureScreenshots){
      var bitmap=new RenderTargetBitmap((int)Math.Ceiling(root.ActualWidth),(int)Math.Ceiling(root.ActualHeight),96,96,PixelFormats.Pbgra32);bitmap.Render(root);
      var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));using(var output=File.Create(Path.ChangeExtension(layoutPath,"png")))encoder.Save(output);
      }
    }catch(Exception ex){SmokeTrace("managed failure: "+ex);Console.Error.WriteLine(ex);Application.Current.Shutdown(1);return;} SmokeTrace("video fixture begin");_=AddFiles(new[]{fixture});}));
   }else _=AddFiles(new[]{fixture});
  }};
  Closing+=(_,_)=>{SaveWindowPlacement();SaveLibraryView();SaveProgress();};
  InitSystemVolume(); Closed+=(_,_)=>{closing=true;photoPrefsSaveTimer?.Stop();DisposeSystemVolume();CompositionTarget.Rendering-=SpectrumFrame;spectrumReader.Dispose();musicIdleTimer.Stop();photoIdleTimer.Stop();deviceChangeTimer?.Stop();sleepDeadline=null;ReleasePowerRequest();ClosePiP();CancelSwipe();StopSlideshow();ShutdownTvOutput();photoDecodeCache.Dispose();backgroundPlayer?.Dispose();DisconnectCast(false);rendererDiscovery?.Stop();rendererDiscovery?.Dispose();rendererDiscovery=null;foreach(var item in castDevices.Values)item.Dispose();castDevices.Clear();videoIdleTimer.Stop();CancelLyricScroll();CancelTrackTransition();CancelSeekFade();SaveProgress();closing=true;warmup?.Cancel();ticker.Stop();scanTicker.Stop();enrichment?.Cancel();subtitles?.Cancel();scan?.Cancel();player.Stop();video.MediaPlayer=null;media?.Dispose();player.Dispose();engine.Dispose();foreach(var path in temps)try{File.Delete(path);}catch{}};
 }
 void RouteKey(object sender,System.Windows.Input.KeyEventArgs e){
  if(lyricList.IsKeyboardFocusWithin && e.Key==System.Windows.Input.Key.Enter){if(!e.IsRepeat&&lyricList.SelectedItem is ListBoxItem{Tag:int index})SeekLyric(index);e.Handled=true;return;}
  if(lyricList.IsKeyboardFocusWithin&&(e.Key==System.Windows.Input.Key.Up||e.Key==System.Windows.Input.Key.Down))return;
  // Dedicated multimedia keys must retain their own action even when search has focus.
  switch(e.Key){
   case System.Windows.Input.Key.MediaNextTrack:if(!e.IsRepeat)Next();e.Handled=true;return;
   case System.Windows.Input.Key.MediaPreviousTrack:if(!e.IsRepeat)Previous();e.Handled=true;return;
   case System.Windows.Input.Key.MediaPlayPause:if(!e.IsRepeat&&current!=null)Toggle();e.Handled=true;return;
   case System.Windows.Input.Key.MediaStop:if(!e.IsRepeat&&current!=null)Stop();e.Handled=true;return;
  }
  var focused=System.Windows.Input.Keyboard.FocusedElement;
  // Enter in the library search opens the best result; do not intercept IME composition or other text fields.
  if(ReferenceEquals(focused,search)&&e.Key==System.Windows.Input.Key.Escape){search.Focusable=false;System.Windows.Input.Keyboard.ClearFocus();e.Handled=true;return;}
   if(ReferenceEquals(focused,search)&&browserOpen&&e.Key==System.Windows.Input.Key.Enter&&System.Windows.Input.Keyboard.Modifiers==System.Windows.Input.ModifierKeys.None){
   if(!e.IsRepeat&&filteredMedia.Count>0){search.Focusable=false;System.Windows.Input.Keyboard.ClearFocus();_=OpenChosen(filteredMedia[0]);}
   e.Handled=true;return;
  }
  if(focused is System.Windows.Controls.Primitives.TextBoxBase or PasswordBox or ComboBox)return;
  var mods=System.Windows.Input.Keyboard.Modifiers;
  var key=e.Key==System.Windows.Input.Key.System?e.SystemKey:e.Key;
  if(!ShortcutPolicy.Translate(prefs.ShortcutOverrides,ref key,ref mods))return;
  if(mods==System.Windows.Input.ModifierKeys.Control&&key==System.Windows.Input.Key.O){if(!e.IsRepeat)OpenFiles();e.Handled=true;return;}
  if((mods&(System.Windows.Input.ModifierKeys.Control|System.Windows.Input.ModifierKeys.Shift|System.Windows.Input.ModifierKeys.Windows))!=0)return;
  if(mods==System.Windows.Input.ModifierKeys.Alt){
   if(key==System.Windows.Input.Key.Left||key==System.Windows.Input.Key.Up){MoveSection(-1);e.Handled=true;}
   else if(key==System.Windows.Input.Key.Right||key==System.Windows.Input.Key.Down){MoveSection(1);e.Handled=true;}
   return;
  }
  switch(key){
   case System.Windows.Input.Key.Escape: if(videoFocus)ToggleVideoFullscreen();else if(photoFocus){StopSlideshow();ExitPhotoFullscreen();}else if(fullscreen)FullScreen();else if(!browserOpen&&current!=null){var item=current;ChangeSection(item.Kind);selectedMediaLocation=item.Location;RefreshLibraryTileVisuals();ScrollEntryIntoView(item.Location);}else return;break;
   case System.Windows.Input.Key.F: if(!e.IsRepeat)FullScreen();break;
   case System.Windows.Input.Key.Space: if(!e.IsRepeat){if(currentMode=="photo"){if(SlideshowActive)StopSlideshow();else StartSlideshow();}else Toggle();}break;
   case System.Windows.Input.Key.D0:if(currentMode!="photo"&&currentMode!="video")return;ResetPhotoView();ResetVideoView();if(currentMode=="video"&&videoQuarterTurns!=0)RotateLocalVideo(0,true);break;
   case System.Windows.Input.Key.Enter:
    if(!e.IsRepeat){if(browserOpen&&chosenIds.Count>0)_=OpenChosen();else if(browserOpen&&selectedMediaLocation!=null&&filteredMedia.FirstOrDefault(x=>x.Location==selectedMediaLocation) is Entry picked)_=OpenChosen(picked);else if(browserOpen&&filteredMedia.Count>0)_=OpenChosen(filteredMedia[0]);else if(current!=null)Toggle();}break;
   case System.Windows.Input.Key.Up:if(videoFocus){WakeVideoToolbar();volume.Value=Math.Min(100,volume.Value+5);}else MoveItem(-1);break;
   case System.Windows.Input.Key.Down:if(videoFocus){WakeVideoToolbar();volume.Value=Math.Max(0,volume.Value-5);}else MoveItem(1);break;
   case System.Windows.Input.Key.Left:if(currentMode=="photo"&&!browserOpen){Previous();break;}if(current!=null&&player.Length>0){if(player.IsSeekable)SeekTo(Math.Max(0,player.Time/1000.0-5));}else MoveSection(-1);break;
   case System.Windows.Input.Key.Right:if(currentMode=="photo"&&!browserOpen){Next();break;}if(current!=null&&player.Length>0){if(player.IsSeekable)SeekTo(Math.Min(player.Length/1000.0,player.Time/1000.0+5));}else MoveSection(1);break;
   default:return;
  }
  e.Handled=true;
 }
 bool restoreLibraryAnchorPending;
 void SaveLibraryView(){
  if(Environment.GetEnvironmentVariable("CI")=="true")return;
  prefs.LastSection=section;prefs.LastMediaFilter=mediaFilter;prefs.LastFolderFilter=folderFilter;prefs.LastExpandedPlayer=expandedPlayer;
  prefs.GridMedia=gridMedia;prefs.LyricsShown=lyricsShown;prefs.LyricsExpanded=lyricsExpanded;prefs.Volume=volume.Value;prefs.Shuffle=shuffle;
  if(selectedMediaLocation is string anchor&&anchor.Length>0)prefs.LastLibraryAnchor=anchor;
  else if(chosenIds.FirstOrDefault() is string chosen&&chosen.Length>0)prefs.LastLibraryAnchor=chosen;
  prefs.Save();
 }
 void RestoreLibraryView(){
  section=sections.Contains(prefs.LastSection)?prefs.LastSection:"Home";
  mediaFilter=prefs.LastMediaFilter;folderFilter=prefs.LastFolderFilter;expandedPlayer=prefs.LastExpandedPlayer&&current!=null;
  if(current!=null){section="Now playing";mediaFilter="All media";folderFilter="";sourceScope="";expandedPlayer=true;}
  else if(section=="Now playing"){mediaFilter="All media";folderFilter="";sourceScope="";expandedPlayer=false;}
  restoreLibraryAnchorPending=!string.IsNullOrEmpty(prefs.LastLibraryAnchor);ResizeBrowser(false);Render();
 }
 void RestoreLibraryAnchor(){
  if(!restoreLibraryAnchorPending)return;
  int index=filteredMedia.FindIndex(e=>e.Location==prefs.LastLibraryAnchor);
  if(index<0)return;
  if(index>=mediaLimit){mediaLimit=((index/2000)+1)*2000;Render();return;}
  restoreLibraryAnchorPending=false;
  var target=prefs.LastLibraryAnchor;
  Dispatcher.BeginInvoke(DispatcherPriority.Loaded,new Action(()=>ScrollEntryIntoView(target)));
 }
 void ChangeSection(string value){DebugEvent("section "+value);
  librarySmoothScroll?.StopAnimation();
  section=value;sourceScope="";expandedPlayer=value=="Now playing"&&current!=null;mediaFilter=value is "Videos" or "Music" or "Photos"?value:"All media";folderFilter="";chosenIds.Clear();selectedMediaLocation=null;mediaLimit=2000;
  ResizeBrowser(true);Render();
 }
 void ResizeBrowser(bool animate){
  bool wasOpen=browserOpen;
  browserOpen=!expandedPlayer||current==null;
  mediaBrowser.Visibility=browserOpen?Visibility.Visible:Visibility.Collapsed;
  mediaBrowser.Height=double.NaN;mediaBrowser.BeginAnimation(UIElement.OpacityProperty,null);mediaBrowser.Opacity=1;
  // Only fade when transitioning from player -> browser; never re-rasterize the entire grid on tab switches.
  if(animate&&!wasOpen&&browserOpen&&EffectsEnabled)mediaBrowser.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.78,1,TimeSpan.FromMilliseconds(120)){EasingFunction=new QuadraticEase{EasingMode=EasingMode.EaseOut}});
  playbackLayout.Visibility=!browserOpen&&(currentMode is "video" or "music")?Visibility.Visible:Visibility.Collapsed;
  image.Visibility=!browserOpen&&currentMode=="photo"?Visibility.Visible:Visibility.Collapsed;if(image.Visibility!=Visibility.Visible)HidePhotoFilmstrip(true);
  empty.Visibility=Visibility.Collapsed;UpdateSpectrumLayout();
  if(browserOpen&&libraryViewDirty)PopulateLibraryRows();
 }
 void MoveSection(int direction){int index=Array.IndexOf(sections,section);ChangeSection(sections[Math.Clamp(index+direction,0,sections.Length-1)]);}
 void MoveItem(int direction){
  if(filteredMedia.Count==0)return;
  if(!browserOpen){expandedPlayer=false;ResizeBrowser(true);}
  int i=selectedMediaLocation!=null?filteredMedia.FindIndex(e=>e.Location==selectedMediaLocation):-1;
  if(i<0&&current!=null)i=filteredMedia.FindIndex(e=>e.Location==current.Location);
  i=i<0?(direction>0?0:filteredMedia.Count-1):Math.Clamp(i+direction,0,filteredMedia.Count-1);
  selectedMediaLocation=filteredMedia[i].Location;
  RefreshLibraryTileVisuals();
  ScrollEntryIntoView(selectedMediaLocation);
 }
 static readonly Lazy<ControlTemplate> StandardButtonTemplate=new(()=>(ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
  <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
   <Border x:Name="PressSurface" CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
    <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
   </Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PressSurface" Property="Opacity" Value=".84"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="PressSurface" Property="Opacity" Value=".62"/></Trigger>
    <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".45"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate>
  """));
 static readonly Lazy<ControlTemplate> HoverPillButtonTemplate=new(()=>(ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
  <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
   <Grid>
    <Border x:Name="HoverLayer" CornerRadius="8" Background="#1C888888" Opacity="0"/>
    <Border x:Name="PressSurface" CornerRadius="8" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
     <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
    </Border>
   </Grid>
   <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="HoverLayer" Property="Opacity" Value="1"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="PressSurface" Property="Opacity" Value=".62"/></Trigger>
    <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".45"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate>
  """));
 Button B(string text,Action action){var b=new Button{Content=I18n.T(text),Padding=new Thickness(10,6,10,6),MinHeight=34,MinWidth=34,Margin=new Thickness(3),Background=buttonFill,Foreground=ink,BorderBrush=Brushes.Transparent,BorderThickness=new Thickness(0),Cursor=System.Windows.Input.Cursors.Hand,FocusVisualStyle=null};StyleButton(b);b.Click+=(_,_)=>action();return b;}
 void StyleButton(Button b){b.Template=StandardButtonTemplate.Value;b.HorizontalContentAlignment=HorizontalAlignment.Center;}
 void StyleIconButton(Button b){b.Template=HoverPillButtonTemplate.Value;b.HorizontalContentAlignment=HorizontalAlignment.Center;}
 internal void StyleNavButton(Button b){b.Template=HoverPillButtonTemplate.Value;b.HorizontalContentAlignment=HorizontalAlignment.Left;}
 bool EffectsEnabled=>!prefs.DisableEffects&&SystemParameters.ClientAreaAnimation;
 Brush Gradient()=>artworkGradient;
 System.Windows.Shapes.Ellipse? liveRecord;
 ImageSource? liveRecordSource;
 static Brush RecordBrush(ImageSource? source){
  var fallback=new LinearGradientBrush(Color.FromRgb(43,43,43),Color.FromRgb(12,12,12),45);
  if(source is not BitmapSource bitmap||bitmap.PixelWidth<=0||bitmap.PixelHeight<=0)return fallback;
  try{
   var scaled=new TransformedBitmap(bitmap,new ScaleTransform(24.0/bitmap.PixelWidth,24.0/bitmap.PixelHeight));
   var converted=new FormatConvertedBitmap(scaled,PixelFormats.Bgra32,null,0);
   int stride=converted.PixelWidth*4;
   var pixels=new byte[stride*converted.PixelHeight];converted.CopyPixels(pixels,stride,0);
   var bins=new Dictionary<int,(double weight,double r,double g,double b,int count)>();
   for(int i=0;i<pixels.Length;i+=4){
    if(pixels[i+3]<=220)continue;
    double r=pixels[i+2]/255.0,g=pixels[i+1]/255.0,b=pixels[i]/255.0;
    double hi=Math.Max(r,Math.Max(g,b)),lo=Math.Min(r,Math.Min(g,b));
    double weight=.15+2.5*(hi-lo)*(hi>.12?1:.3);
    int key=(int)(r*7.99)*64+(int)(g*7.99)*8+(int)(b*7.99);
    bins.TryGetValue(key,out var old);bins[key]=(old.weight+weight,old.r+r,old.g+g,old.b+b,old.count+1);
   }
   if(bins.Count==0)return fallback;
   var best=bins.Values.OrderByDescending(x=>x.weight).First();
   byte Channel(double value,double factor,double basis)=>(byte)Math.Clamp(Math.Round((value/best.count*factor+basis)*255),0,255);
   Color Shade(double factor,double basis)=>Color.FromRgb(Channel(best.r,factor,basis),Channel(best.g,factor,basis),Channel(best.b,factor,basis));
   var brush=new LinearGradientBrush{StartPoint=new Point(0,0),EndPoint=new Point(1,1)};
   brush.GradientStops.Add(new GradientStop(Shade(.70,.06),0));
   brush.GradientStops.Add(new GradientStop(Shade(.28,.025),.55));
   brush.GradientStops.Add(new GradientStop(Shade(.51,.04),1));brush.Freeze();return brush;
  }catch{return fallback;}
 }
 void UpdateRecordTint(){
  if(liveRecord==null||ReferenceEquals(liveRecordSource,cover.Source))return;
  liveRecordSource=cover.Source;liveRecord.Fill=RecordBrush(liveRecordSource);
 }
 Grid AlbumVisual(WImage picture,FrameworkElement fallback){
  const double size=268;
  double radius=Math.Round(size*.09);
  var shell=new Grid{Width=size*1.16,Height=size,HorizontalAlignment=HorizontalAlignment.Center,ClipToBounds=false};
  var record=new Grid{Width=size*.91,Height=size*.91,HorizontalAlignment=HorizontalAlignment.Left,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(size*.22,0,0,0)};
  var recordFace=new System.Windows.Shapes.Ellipse{Fill=RecordBrush(picture.Source)};
  record.Children.Add(recordFace);
  if(ReferenceEquals(picture,cover)){liveRecord=recordFace;liveRecordSource=picture.Source;}
  var grooveBrush=new SolidColorBrush(Color.FromArgb(18,255,255,255));grooveBrush.Freeze();
  for(int n=0;n<9;n++)record.Children.Add(new System.Windows.Shapes.Ellipse{Stroke=grooveBrush,StrokeThickness=1,Margin=new Thickness((n+2)*size*.035)});
  record.Children.Add(new System.Windows.Shapes.Ellipse{Fill=panel,Width=size*.24,Height=size*.24});
  record.Children.Add(new System.Windows.Shapes.Ellipse{Fill=Brushes.Black,Width=6,Height=6});
  shell.Children.Add(record);
  if(ReferenceEquals(picture,cover)){rimSpectrum.Width=size*1.09;rimSpectrum.Height=size*1.09;rimSpectrum.HorizontalAlignment=HorizontalAlignment.Left;rimSpectrum.VerticalAlignment=VerticalAlignment.Center;rimSpectrum.Margin=new Thickness(size*.13,0,0,0);rimSpectrum.Visibility=Visibility.Collapsed;shell.Children.Add(rimSpectrum);}
  var shadowWrap=new Border{Width=size,Height=size,HorizontalAlignment=HorizontalAlignment.Left,CornerRadius=new CornerRadius(radius),Effect=new System.Windows.Media.Effects.DropShadowEffect{BlurRadius=28,ShadowDepth=10,Opacity=.42,Color=Colors.Black}};
  var clip=new RectangleGeometry(new Rect(0,0,size,size),radius,radius);clip.Freeze();
  var art=new Grid{Width=size,Height=size,Clip=clip};
  art.Children.Add(new Border{CornerRadius=new CornerRadius(radius),Background=Gradient()});art.Children.Add(fallback);
  picture.Width=size;picture.Height=size;picture.Stretch=Stretch.UniformToFill;RenderOptions.SetBitmapScalingMode(picture,BitmapScalingMode.HighQuality);art.Children.Add(picture);
  art.Children.Add(new Border{CornerRadius=new CornerRadius(radius),BorderBrush=outline,BorderThickness=new Thickness(1),IsHitTestVisible=false});
  shadowWrap.Child=art;
  shell.Children.Add(shadowWrap);return shell;
 }
 void BuildCoverBackdrop(){
  foreach(var img in new[]{previousBackdrop,nextBackdrop}){img.Effect=new System.Windows.Media.Effects.BlurEffect{Radius=82,KernelType=System.Windows.Media.Effects.KernelType.Gaussian};img.RenderTransformOrigin=new Point(.5,.5);img.RenderTransform=new ScaleTransform(1.22,1.22);img.Opacity=.62;coverBackdrop.Children.Add(img);}
  coverBackdrop.Children.Add(new Border{Background=musicScrim});coverBackdrop.Visibility=Visibility.Collapsed;
 }
 void UpdateCoverBackdrop(){
  UpdateRecordTint();
  bool visible=currentMode=="music"&&!browserOpen&&cover.Source!=null;
  if(musicBackdropActive!=visible){musicBackdropActive=visible;UpdateChromeTranslucency();}
  coverBackdrop.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
  if(!visible||ReferenceEquals(backdropSource,cover.Source))return;
  previousBackdrop.Source=backdropSource;backdropSource=cover.Source;nextBackdrop.Source=backdropSource;
  nextBackdrop.BeginAnimation(UIElement.OpacityProperty,null);nextBackdrop.Opacity=.62;
  if(EffectsEnabled){var fade=new DoubleAnimation(0,.62,TimeSpan.FromMilliseconds(820));fade.Completed+=(_,_)=>{if(ReferenceEquals(nextBackdrop.Source,backdropSource))previousBackdrop.Source=null;};nextBackdrop.BeginAnimation(UIElement.OpacityProperty,fade);}else previousBackdrop.Source=null;
 }
 void UpdateSpectrumLayout(){
  bool enabled=prefs.SpectrumEnabled&&currentMode=="music"&&!browserOpen;
  int style=Math.Clamp(prefs.SpectrumStyle,0,26);bool radial=SpectrumView.Radial(style);
  foreach(var view in new[]{compactSpectrum,fullSpectrum,rimSpectrum}){view.StyleIndex=style;view.Ink=ink;view.InvalidateVisual();}
  compactSpectrum.Visibility=enabled&&!fullscreen&&lyricsShown?Visibility.Visible:Visibility.Collapsed;
  fullSpectrum.Visibility=enabled&&fullscreen&&!radial?Visibility.Visible:Visibility.Collapsed;
  rimSpectrum.Visibility=enabled&&fullscreen&&radial?Visibility.Visible:Visibility.Collapsed;
  double musicInset=fullscreen&&currentMode=="music"?(Math.Max(82,88*TransportHeightPreference(true))+12)*transportScale+8:0;
  playbackLayout.Margin=fullscreen?new Thickness(0,0,0,musicInset):videoFocus||currentMode=="video"?new Thickness(0):new Thickness(14);
  if(currentMode=="music"&&music.Children.Count>0&&music.Children[0] is FrameworkElement album){double room=Math.Max(24,screen.ActualHeight-musicInset-168);double artScale=Math.Clamp(room/268,.35,fullscreen?1.35:1.05);if(album.LayoutTransform is not ScaleTransform artOld||Math.Abs(artOld.ScaleX-artScale)>.005){var artTransform=new ScaleTransform(artScale,artScale);artTransform.Freeze();album.LayoutTransform=artTransform;}}
  fullSpectrum.Height=Math.Max(60,screen.ActualHeight*(style>=20&&style!=26?.30:.16));fullSpectrum.Margin=new Thickness(0);
  double target=fullscreen&&musicToolbarVisible?-musicInset:0;
  if(Math.Abs((double)spectrumShift.GetAnimationBaseValue(TranslateTransform.YProperty)-target)>.1){double from=spectrumShift.Y;spectrumShift.BeginAnimation(TranslateTransform.YProperty,null);spectrumShift.Y=target;if(EffectsEnabled)spectrumShift.BeginAnimation(TranslateTransform.YProperty,new DoubleAnimation(from,target,TimeSpan.FromMilliseconds(230)){EasingFunction=new QuadraticEase{EasingMode=EasingMode.EaseInOut}});}
  UpdateCoverBackdrop();
 }
 void SpectrumFrame(object? sender,EventArgs args){
  if(args is not RenderingEventArgs e||closing)return;
  bool localVisible=prefs.SpectrumEnabled&&currentMode=="music"&&!browserOpen;
  bool tvNeedsSpectrum=current?.Kind=="Music"&&(tvDisplayWindow!=null||tvReceiver?.SpectrumLeaseActive==true);
  if(!localVisible&&!tvNeedsSpectrum){if(lastSpectrumSample!=0){spectrumReader.Update(0,false);lastSpectrumSample=0;}return;}
  if(e.RenderingTime==lastSpectrumFrame||(e.RenderingTime-lastSpectrumFrame).TotalMilliseconds<7.5)return;
  lastSpectrumFrame=e.RenderingTime;
  if(Stopwatch.GetElapsedTime(lastSpectrumSample).TotalMilliseconds>=25){lastSpectrumSample=Stopwatch.GetTimestamp();spectrumReader.Update(player.Time/1000.0,player.IsPlaying);}
  if(localVisible){var values=spectrumReader.Bands;foreach(var view in new[]{compactSpectrum,fullSpectrum,rimSpectrum})view.Frame(values,e.RenderingTime,EffectsEnabled);}
 }
 void ShowSpectrumPicker(){
  var w=new Window{Title=I18n.T("Spectrum style"),Owner=this,Width=490,Height=570,Background=panel,Foreground=ink,WindowStartupLocation=WindowStartupLocation.CenterOwner};
  var list=new WrapPanel{Margin=new Thickness(10)};var sv=new ScrollViewer{Content=list,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};SmoothScrollBehavior.Attach(sv,()=>EffectsEnabled);w.Content=sv;
  foreach(int index in new[]{1,0}.Concat(Enumerable.Range(2,25))){
   var cell=new StackPanel{Width=196};var preview=new SpectrumView{StyleIndex=index,Preview=true,Height=80,Ink=ink};cell.Children.Add(preview);cell.Children.Add(new TextBlock{Text=I18n.T(SpectrumView.Names[index]),TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap});var b=B("",()=>{prefs.SpectrumStyle=index;prefs.SpectrumEnabled=true;prefs.Save();UpdateSpectrumLayout();w.Close();});b.Content=cell;b.Background=prefs.SpectrumStyle==index?selectionAccent:buttonFill;list.Children.Add(b);
  }w.ShowDialog();
 }
 FrameworkElement FixedMusicLabel(TextBlock label,double height,Thickness margin){
  label.TextWrapping=TextWrapping.NoWrap;label.TextAlignment=TextAlignment.Center;label.Margin=new Thickness(0);
  return new Viewbox{Height=height,Margin=margin,Stretch=Stretch.Uniform,StretchDirection=StretchDirection.DownOnly,HorizontalAlignment=HorizontalAlignment.Stretch,Child=label};
 }
 void BuildMusic(){
  music.Margin=new Thickness(10);music.VerticalAlignment=VerticalAlignment.Center;music.HorizontalAlignment=HorizontalAlignment.Stretch;
  music.Children.Add(AlbumVisual(cover,coverFallback));
  headline.Foreground=ink;music.Children.Add(FixedMusicLabel(headline,38,new Thickness(8,14,8,3)));artistLabel.Foreground=mutedInk;music.Children.Add(FixedMusicLabel(artistLabel,20,new Thickness(8,0,8,0)));
  var actions=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(0,8,0,0)};
  actions.Children.Add(IconButton("heart","Favorites",Favorite));
  actions.Children.Add(IconButton("list","Show media list",ToggleTrackList));
  actions.Children.Add(IconButton("pencil","Edit song information",EditSong));
  var spectrumToggle=IconButton("spectrum","Toggle spectrum",()=>{prefs.SpectrumEnabled=!prefs.SpectrumEnabled;prefs.Save();UpdateSpectrumLayout();});
  actions.Children.Add(spectrumToggle);
  var picker=IconButton("chevronDown","Spectrum style",ShowSpectrumPicker);picker.Content=Glyph("chevronDown",mutedInk,13,1.8);picker.Width=26;actions.Children.Add(picker);
  music.Children.Add(actions);BuildTrackList();
 }
 void BuildTrackList(){
  var header=new DockPanel();DockPanel.SetDock(header,Dock.Top);trackListFace.Children.Add(header);
  var back=IconButton("music","Back to artwork",ToggleTrackList);DockPanel.SetDock(back,Dock.Right);header.Children.Add(back);
  header.Children.Add(new TextBlock{Text=I18n.T("Playlist"),FontSize=18,FontWeight=FontWeights.SemiBold,Foreground=ink,VerticalAlignment=VerticalAlignment.Center});
  trackList.Background=Brushes.Transparent;trackList.Foreground=ink;trackList.BorderThickness=new Thickness(0);trackList.HorizontalContentAlignment=HorizontalAlignment.Stretch;ThinScroll(trackList);ScrollViewer.SetHorizontalScrollBarVisibility(trackList,ScrollBarVisibility.Disabled);SmoothScrollBehavior.Attach(trackList,()=>EffectsEnabled);
  trackListFace.Children.Add(trackList);
  EnableEntryReorder(trackList,(from,to,after)=>{var rows=NavigationList().ToList();if(!OrderPolicy.Move(rows,from,to,after))return;playbackList.Clear();playbackList.AddRange(rows);explicitPlaybackList=true;playedBack.Clear();playedForward.Clear();RenderTrackList();},true);
 }
 void ToggleTrackList(){
  if(flippingTrackList)return;
  bool next=!showingTrackList;
  if(next)RenderTrackList();
  void Swap(){showingTrackList=next;music.Visibility=next?Visibility.Collapsed:Visibility.Visible;trackListFace.Visibility=next?Visibility.Visible:Visibility.Collapsed;}
  if(!EffectsEnabled){Swap();return;}
  flippingTrackList=true;musicFaces.IsHitTestVisible=false;
  musicFaces.BeginAnimation(UIElement.OpacityProperty,null);musicFaces.Opacity=1;
  var scale=new ScaleTransform(1,1);musicFaces.RenderTransformOrigin=new Point(.5,.5);musicFaces.RenderTransform=scale;
  var close=new DoubleAnimation(1,.02,TimeSpan.FromMilliseconds(155)){EasingFunction=new QuadraticEase{EasingMode=EasingMode.EaseIn}};
  close.Completed+=(_,_)=>{
   Swap();
   var open=new DoubleAnimation(.02,1,TimeSpan.FromMilliseconds(205)){EasingFunction=new QuadraticEase{EasingMode=EasingMode.EaseOut}};
   open.Completed+=(_,_)=>{scale.BeginAnimation(ScaleTransform.ScaleXProperty,null);scale.ScaleX=1;musicFaces.RenderTransform=Transform.Identity;musicFaces.IsHitTestVisible=true;flippingTrackList=false;};
   scale.BeginAnimation(ScaleTransform.ScaleXProperty,open);
  };
  scale.BeginAnimation(ScaleTransform.ScaleXProperty,close);
 }
 void RenderTrackList(){
  trackList.Items.Clear();var list=NavigationList().Where(e=>e.Kind=="Music");
  ListBoxItem? active=null;
  foreach(var item in list){
   var row=new ListBoxItem{Tag=item,Padding=new Thickness(5),HorizontalContentAlignment=HorizontalAlignment.Stretch,ContextMenu=SongMenu(item),ToolTip=item.Name};
   var card=new Border{CornerRadius=new CornerRadius(8),Background=current?.Location==item.Location?buttonFill:Brushes.Transparent,Padding=new Thickness(6)};row.Content=card;
   var content=new DockPanel();card.Child=content;
   var thumb=new WImage{Width=56,Height=40,Stretch=Stretch.UniformToFill,Margin=new Thickness(0,0,8,0)};DockPanel.SetDock(thumb,Dock.Left);content.Children.Add(thumb);
   row.Loaded+=async (_,_)=>{try{var art=await MediaThumbnail.Get(item);if(row.IsLoaded&&ReferenceEquals(row.Tag,item))thumb.Source=art.image;}catch{}};
   if(current?.Location==item.Location){var mark=Glyph("music",accent,14,1.65);mark.Margin=new Thickness(6,0,0,0);DockPanel.SetDock(mark,Dock.Right);content.Children.Add(mark);active=row;}
   var labels=new StackPanel{VerticalAlignment=VerticalAlignment.Center};labels.Children.Add(new TextBlock{Text=SongTitle(item),Foreground=ink,TextTrimming=TextTrimming.CharacterEllipsis});var artist=SongArtist(item);if(artist.Length>0)labels.Children.Add(new TextBlock{Text=artist,Foreground=ink,Opacity=.6,FontSize=11,TextTrimming=TextTrimming.CharacterEllipsis});content.Children.Add(labels);
   row.PreviewMouseLeftButtonUp+=(_,e)=>{e.Handled=true;AddToPlaybackList(item);TransitionTrack(item);};
   trackList.Items.Add(row);
  }
  if(active!=null)trackList.ScrollIntoView(active);
 }
 string[]? SavedSong(Entry e)=>prefs.MetadataOverrides.TryGetValue(e.Location,out var edited)?edited:prefs.ResolvedSongs.GetValueOrDefault(e.Location);
 string SongTitle(Entry e)=>current?.Location==e.Location&&!string.IsNullOrWhiteSpace(headline.Text)?headline.Text:SavedSong(e) is string[] v&&v.Length>0?v[0]:Path.GetFileNameWithoutExtension(e.Name);
 string SongArtist(Entry e)=>current?.Location==e.Location?artistLabel.Text:SavedSong(e) is string[] v&&v.Length>1?v[1]:"";
 void AddToPlaybackList(Entry item){if(item.Kind!="Music")return;if(!explicitPlaybackList&&current?.Kind=="Music"){var list=NavigationList().ToList();playbackList.Clear();playbackList.AddRange(list);}explicitPlaybackList=true;if(!playbackList.Any(e=>e.Location==item.Location))playbackList.Add(item);Enqueue(new[]{item});status.Text=I18n.T("Added to playlist");}
 void RemoveFromPlaybackList(Entry item){CancelTrackTransition();if(!explicitPlaybackList&&current?.Kind=="Music"){var list=NavigationList().ToList();playbackList.Clear();playbackList.AddRange(list);}explicitPlaybackList=true;playbackList.RemoveAll(e=>e.Location==item.Location);queue.RemoveAll(e=>e.Location==item.Location);playedBack.RemoveAll(e=>e.Location==item.Location);playedForward.RemoveAll(e=>e.Location==item.Location);Render();status.Text=I18n.T("Removed from playlist");}
 Windows.ApplicationModel.DataTransfer.DataTransferManager? shareManager;
 Windows.Foundation.TypedEventHandler<Windows.ApplicationModel.DataTransfer.DataTransferManager,Windows.ApplicationModel.DataTransfer.DataRequestedEventArgs>? shareRequested;
 async void ShareMediaFile(Entry item){
  if(!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath))return;
  try{
   if(!OperatingSystem.IsWindowsVersionAtLeast(10))throw new PlatformNotSupportedException();
   var file=await Windows.Storage.StorageFile.GetFileFromPathAsync(item.Uri.LocalPath);
   var hwnd=new WindowInteropHelper(this).Handle;
   var manager=Windows.ApplicationModel.DataTransfer.DataTransferManagerInterop.GetForWindow(hwnd);
   if(shareManager!=null&&shareRequested!=null)shareManager.DataRequested-=shareRequested;
   shareManager=manager;
   shareRequested=(_,args)=>{args.Request.Data.Properties.Title=item.Name;args.Request.Data.SetStorageItems(new Windows.Storage.IStorageItem[]{file},true);};
   manager.DataRequested+=shareRequested;
   Windows.ApplicationModel.DataTransfer.DataTransferManagerInterop.ShowShareUIForWindow(hwnd);
  }catch{
   if(PopupTheme.Show(this,I18n.T("System sharing unavailable. Open file location instead?"),I18n.T("Share file…"),MessageBoxButton.YesNo,MessageBoxImage.Information)==MessageBoxResult.Yes)RevealFile(item);
  }
 }
 internal static void OpenExternalUrl(string url,Action<string>? onError=null){if(!Uri.TryCreate(url,UriKind.Absolute,out var uri)||!(string.Equals(uri.Scheme,Uri.UriSchemeHttp,StringComparison.OrdinalIgnoreCase)||string.Equals(uri.Scheme,Uri.UriSchemeHttps,StringComparison.OrdinalIgnoreCase)||string.Equals(uri.Scheme,"ms-settings",StringComparison.OrdinalIgnoreCase))){var msg="Blocked invalid external URL scheme.";if(onError!=null)onError(msg);else Debug.WriteLine(msg);return;}Exception? lastError=null;try{Process.Start(new ProcessStartInfo(url){UseShellExecute=true});return;}catch(Exception ex){lastError=ex;Debug.WriteLine("OpenExternalUrl shell failed: "+ex.Message);}try{Process.Start(new ProcessStartInfo("explorer.exe",url){UseShellExecute=false,CreateNoWindow=true});return;}catch(Exception ex){lastError=ex;Debug.WriteLine("OpenExternalUrl explorer failed: "+ex.Message);}if(string.Equals(uri.Scheme,Uri.UriSchemeHttp,StringComparison.OrdinalIgnoreCase)||string.Equals(uri.Scheme,Uri.UriSchemeHttps,StringComparison.OrdinalIgnoreCase)){try{Process.Start(new ProcessStartInfo("rundll32.exe","url.dll,FileProtocolHandler "+url){UseShellExecute=false,CreateNoWindow=true});return;}catch(Exception ex){lastError=ex;Debug.WriteLine("OpenExternalUrl rundll32 failed: "+ex.Message);}}var message=lastError?.Message??"Failed to open external URL.";if(onError!=null)onError(message);else Debug.WriteLine(message);} void RevealFile(Entry item){if(!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath))return;try{var launch=new ProcessStartInfo("explorer.exe"){UseShellExecute=false};launch.Arguments="/select,\""+item.Uri.LocalPath+"\"";Process.Start(launch);}catch(Exception ex){status.Text=ex.Message;}}
 void TrashSong(Entry item){
  if(!item.Uri.IsFile)return;
  if(PopupTheme.Show(this,item.Uri.LocalPath+"\n\n"+I18n.T("Move this file to the Trash?"),I18n.T("Delete file from device"),MessageBoxButton.YesNo,MessageBoxImage.Warning,MessageBoxResult.No)!=MessageBoxResult.Yes)return;
  CancelTrackTransition();if(current?.Location==item.Location){Stop();media?.Dispose();media=null;}
  try{Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(item.Uri.LocalPath,Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs,Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin,Microsoft.VisualBasic.FileIO.UICancelOption.ThrowException);
   RemoveFromPlaybackList(item);library.RemoveAll(e=>e.Location==item.Location);history.RemoveAll(e=>e.Location==item.Location);prefs.History.RemoveAll(e=>e.Location==item.Location);foreach(var collection in prefs.Collections)collection.Entries.RemoveAll(e=>e.Location==item.Location);prefs.Favorites.Remove(item.Location);prefs.MetadataOverrides.Remove(item.Location);prefs.Resume.Remove(item.Location);prefs.Save();Render();_=Scan();
  }catch(Exception ex){status.Text=ex.Message;}
 }
 void CopyMediaFile(Entry item){if(!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath)){status.Text=I18n.T("File unavailable");return;}try{var files=new System.Collections.Specialized.StringCollection();files.Add(item.Uri.LocalPath);Clipboard.SetFileDropList(files);status.Text=I18n.T("File copied");}catch(Exception){status.Text=I18n.T("Cannot copy file");}}
 ContextMenu SongMenu(Entry item){var menu=new ContextMenu();void Add(string label,Action action,bool enabled=true){var entry=new MenuItem{Header=I18n.T(label),IsEnabled=enabled};entry.Click+=(_,_)=>action();menu.Items.Add(entry);}
  if(item.Kind=="Music")Add("Edit song information",()=>EditSong(item));
  if(item.Kind is "Photos" or "Videos")Add("Edit media information",()=>EditPhotoInformation(item));
  if(item.Kind is "Music" or "Photos" or "Videos")menu.Items.Add(SavedCollectionMenu(item,"Add to collection"));
  if(item.Uri.IsFile){Add("Copy file",()=>CopyMediaFile(item));Add("Share file…",()=>ShareMediaFile(item));}else Add("Copy stream URL",()=>{try{Clipboard.SetText(item.Uri.AbsoluteUri);}catch(Exception ex){status.Text=ex.Message;}});
  Add("Open file location",()=>RevealFile(item),item.Uri.IsFile);
  if(item.Uri.IsFile){menu.Items.Add(new Separator());Add("Delete file from device",()=>TrashSong(item));}
  return menu;
 }
 MenuItem SavedCollectionMenu(Entry item,string label){
  var menu=new MenuItem{Header=I18n.T(label)};
  foreach(var collection in prefs.Collections){
   var row=new MenuItem{Header=collection.Name,IsEnabled=!collection.Entries.Any(e=>e.Location==item.Location)};
   row.Click+=(_,_)=>{if(!collection.Entries.Any(e=>e.Location==item.Location)){collection.Entries.Add(item);prefs.Save();}};menu.Items.Add(row);
  }
  if(menu.Items.Count>0)menu.Items.Add(new Separator());
  var create=new MenuItem{Header=I18n.T("New collection")};create.Click+=(_,_)=>{var name=new TextBox{Width=280};if(!Dialog("New collection",name)||string.IsNullOrWhiteSpace(name.Text))return;var collection=new SavedCollection{Name=name.Text.Trim()};collection.Entries.Add(item);prefs.Collections.Add(collection);prefs.Save();};menu.Items.Add(create);return menu;
 }

 static string? PhotoExifTool(){
  var fixedPaths=new[]{Path.Combine(AppContext.BaseDirectory,"exiftool.exe"),Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),"ExifTool","exiftool.exe"),Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"ExifTool","exiftool.exe")};
  var paths=(Environment.GetEnvironmentVariable("PATH")??"").Split(Path.PathSeparator,StringSplitOptions.RemoveEmptyEntries).Select(p=>p.Trim('"')).Where(Path.IsPathFullyQualified).Select(p=>Path.Combine(p,"exiftool.exe"));
  return fixedPaths.Concat(paths).FirstOrDefault(File.Exists);
 }
 static bool ValidPhotoTag(string key){
  if(!System.Text.RegularExpressions.Regex.IsMatch(key,@"^[A-Za-z0-9_-]+:[A-Za-z0-9_]+$"))return false;
  var parts=key.Split(':');return !new[]{"file","system","exiftool","composite","icc_profile","quicktime","zip"}.Contains(parts[0].ToLowerInvariant())&&!parts[1].Equals("all",StringComparison.OrdinalIgnoreCase);
 }
 static async Task<(int code,string output,string errors)> RunPhotoExif(Entry item,IEnumerable<string> args){
  try{
   var tool=PhotoExifTool();if(tool==null)return(-1,"",I18n.T("ExifTool is not installed."));
   var info=new ProcessStartInfo(tool){UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true,StandardOutputEncoding=Encoding.UTF8,StandardErrorEncoding=Encoding.UTF8};
   foreach(var arg in args)info.ArgumentList.Add(arg);info.ArgumentList.Add("--");info.ArgumentList.Add(item.Uri.LocalPath);
   using var process=Process.Start(info);if(process==null)return(-1,"","Cannot start ExifTool");
   var output=process.StandardOutput.ReadToEndAsync();var errors=process.StandardError.ReadToEndAsync();await process.WaitForExitAsync();return(process.ExitCode,await output,await errors);
  }catch(Exception ex){return(-1,"",ex.Message);}
 }
 async void AdvancedPhotoEditor(Entry item,Window? owner=null){
  var win=new Window{Owner=owner??this,Title=I18n.T("Advanced photo metadata"),Width=800,Height=700,MinWidth=650,MinHeight=480,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=surface,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(16)};win.Content=dock;
  var header=new StackPanel();DockPanel.SetDock(header,Dock.Top);dock.Children.Add(header);
  header.Children.Add(new TextBlock{Text=item.Uri.LocalPath,TextWrapping=TextWrapping.Wrap,Opacity=.75,Margin=new Thickness(0,0,0,8)});
  var gps=new StackPanel{Orientation=Orientation.Horizontal};header.Children.Add(new TextBlock{Text=I18n.T("Capture location (GPS)"),FontWeight=FontWeights.SemiBold});header.Children.Add(gps);
  var lat=new TextBox{Width=145,Margin=new Thickness(4),ToolTip=I18n.T("Latitude")};var lon=new TextBox{Width=145,Margin=new Thickness(4),ToolTip=I18n.T("Longitude")};
  gps.Children.Add(new TextBlock{Text=I18n.T("Latitude"),VerticalAlignment=VerticalAlignment.Center});gps.Children.Add(lat);gps.Children.Add(new TextBlock{Text=I18n.T("Longitude"),VerticalAlignment=VerticalAlignment.Center});gps.Children.Add(lon);
  var rows=new Dictionary<string,string>();var changes=new Dictionary<string,string>();bool busy=false,ready=false;
  var search=new TextBox{Margin=new Thickness(0,8,0,8),ToolTip=I18n.T("Search metadata tags")};header.Children.Add(new TextBlock{Text=I18n.T("Search metadata tags")});header.Children.Add(search);
  var footer=new StackPanel();DockPanel.SetDock(footer,Dock.Bottom);dock.Children.Add(footer);
  var tag=new TextBox{Width=205,Margin=new Thickness(3),ToolTip="IFD0:Make"};var value=new TextBox{MinWidth=240,Margin=new Thickness(3),ToolTip=I18n.T("Metadata value")};
  var edit=new StackPanel{Orientation=Orientation.Horizontal};edit.Children.Add(tag);edit.Children.Add(value);footer.Children.Add(edit);
  var count=new TextBlock{Margin=new Thickness(0,4,0,4)};footer.Children.Add(count);
  footer.Children.Add(new TextBlock{Text=I18n.T("Writable tags only; binary and protected tags may be read-only. Separate list values with |."),TextWrapping=TextWrapping.Wrap,Opacity=.75});
  footer.Children.Add(new TextBlock{Text=I18n.T("Writes metadata to the original file without recompressing image pixels. ExifTool keeps an _original backup."),TextWrapping=TextWrapping.Wrap,Opacity=.75,Margin=new Thickness(0,4,0,4)});
  var note=new TextBox{IsReadOnly=true,TextWrapping=TextWrapping.Wrap,MaxHeight=85,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Margin=new Thickness(0,4,0,4)};footer.Children.Add(note);
  var actions=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};footer.Children.Add(actions);
  var list=new ListBox{Background=panel,Foreground=ink};dock.Children.Add(list);
  Button? save=null;void Fill(){
   var q=search.Text;list.Items.Clear();
   foreach(var key in rows.Keys.Concat(changes.Keys).Distinct().OrderBy(k=>k,StringComparer.OrdinalIgnoreCase)){
    var v=changes.GetValueOrDefault(key,rows.GetValueOrDefault(key,""));if(q.Length>0&&!key.Contains(q,StringComparison.OrdinalIgnoreCase)&&!v.Contains(q,StringComparison.OrdinalIgnoreCase))continue;
    list.Items.Add(new ListBoxItem{Tag=key,Content=(changes.ContainsKey(key)?"* ":"")+key+"    "+(v.Length==0?"—":v),ToolTip=v});
   }
   count.Text=I18n.T("Pending changes: {0}",changes.Count.ToString());if(save!=null)save.IsEnabled=ready&&!busy&&changes.Count>0;
  }
  void Stage(bool remove){
   var key=tag.Text.Trim();if(!ready||busy)return;
   if(!ValidPhotoTag(key)||(!remove&&string.IsNullOrEmpty(value.Text))){note.Text=I18n.T("Invalid metadata tag.");return;}
   if(key.StartsWith("GPS:",StringComparison.OrdinalIgnoreCase))changes.Remove("GPS:all");
   var v=remove?"":value.Text;if(rows.GetValueOrDefault(key,"")==v)changes.Remove(key);else changes[key]=v;note.Text="";Fill();
  }
  double? Coordinate(string text){return double.TryParse(text.Trim(),System.Globalization.NumberStyles.Float,System.Globalization.CultureInfo.InvariantCulture,out var n)&&double.IsFinite(n)?n:null;}
  void SetGPS(){
   if(!ready||busy)return;var a=Coordinate(lat.Text);var b=Coordinate(lon.Text);
   if(!a.HasValue||!b.HasValue||Math.Abs(a.Value)>90||Math.Abs(b.Value)>180){note.Text=I18n.T("Enter valid decimal GPS coordinates.");return;}
   changes.Remove("GPS:all");changes["GPS:GPSLatitude"]=Math.Abs(a.Value).ToString(System.Globalization.CultureInfo.InvariantCulture);changes["GPS:GPSLatitudeRef"]=a.Value<0?"S":"N";changes["GPS:GPSLongitude"]=Math.Abs(b.Value).ToString(System.Globalization.CultureInfo.InvariantCulture);changes["GPS:GPSLongitudeRef"]=b.Value<0?"W":"E";note.Text="";Fill();
  }
  void ClearGPS(){if(!ready||busy)return;foreach(var key in changes.Keys.Where(k=>k.StartsWith("GPS:",StringComparison.OrdinalIgnoreCase)).ToArray())changes.Remove(key);changes["GPS:all"]="";lat.Clear();lon.Clear();Fill();}
  gps.Children.Add(B("Set GPS",SetGPS));gps.Children.Add(B("Remove EXIF GPS",ClearGPS));
  edit.Children.Add(B("Stage tag change",()=>Stage(false)));edit.Children.Add(B("Remove tag",()=>Stage(true)));
  search.TextChanged+=(_,_)=>Fill();list.SelectionChanged+=(_,_)=>{if(list.SelectedItem is ListBoxItem{Tag:string key}){tag.Text=key;value.Text=changes.GetValueOrDefault(key,rows.GetValueOrDefault(key,""));}};
  async Task Refresh(){
   busy=true;ready=false;Fill();var result=await RunPhotoExif(item,new[]{"-j","-G1","-s","-n","-a","-EXIF:all","-XMP:all","-IPTC:all","-MakerNotes:all"});
   rows.Clear();changes.Clear();note.Text=result.errors;
   try{
    if(result.code==0){using var json=JsonDocument.Parse(result.output);foreach(var p in json.RootElement[0].EnumerateObject())if(p.Name.Contains(':'))rows[p.Name]=p.Value.ValueKind==JsonValueKind.Array?string.Join(" | ",p.Value.EnumerateArray().Select(v=>v.ToString())):p.Value.ToString();ready=true;}
    else if(!string.IsNullOrWhiteSpace(result.output))note.Text+=result.output;
   }catch(Exception ex){note.Text+=ex.Message;}
   var a=Coordinate(rows.GetValueOrDefault("GPS:GPSLatitude",""));var b=Coordinate(rows.GetValueOrDefault("GPS:GPSLongitude",""));
   lat.Text=a.HasValue?(rows.GetValueOrDefault("GPS:GPSLatitudeRef")=="S"?-Math.Abs(a.Value):a.Value).ToString(System.Globalization.CultureInfo.InvariantCulture):"";
   lon.Text=b.HasValue?(rows.GetValueOrDefault("GPS:GPSLongitudeRef")=="W"?-Math.Abs(b.Value):b.Value).ToString(System.Globalization.CultureInfo.InvariantCulture):"";
   busy=false;Fill();
  }
  actions.Children.Add(B("Install ExifTool",()=>{OpenExternalUrl("https://exiftool.org/install.html",msg=>status.Text=msg);}));
  actions.Children.Add(B("Reload metadata",()=>{if(!busy)_=Refresh();}));
  save=B("Save metadata",async ()=>{
   if(!ready||busy||changes.Count==0)return;
   if(PopupTheme.Show(win,I18n.T("Write changes to the original photo?"),I18n.T("Save metadata"),MessageBoxButton.YesNo,MessageBoxImage.Warning)!=MessageBoxResult.Yes)return;
   var edits=changes.OrderBy(p=>p.Key).Select(p=>"-"+p.Key+"="+p.Value).ToArray();busy=true;Fill();
   var result=await RunPhotoExif(item,new[]{"-n","-sep"," | "}.Concat(edits));var report=result.output+"\n"+result.errors;
   if(result.code==0){MediaThumbnail.Invalidate(item.Location);if(current?.Location==item.Location){try{image.Source=await Task.Run(()=>Bitmap(File.ReadAllBytes(item.Uri.LocalPath)));}catch{}}Render();await Refresh();note.Text=report;}
   else{busy=false;note.Text=report;Fill();}
  });actions.Children.Add(save);actions.Children.Add(B("Done",()=>{if(!busy)win.Close();}));
  win.Closing+=(_,e)=>{if(busy)e.Cancel=true;};win.Loaded+=async (_,_)=>await Refresh();Fill();win.ShowDialog();
 }

 void EditPhotoInformation(Entry item){
  var name=new TextBox{Width=340,Text=SavedSong(item) is string[] values&&values.Length>0?values[0]:item.Name};
  var pane=new StackPanel();pane.Children.Add(name);pane.Children.Add(new TextBlock{Text=I18n.T("Display name only; original file is unchanged."),TextWrapping=TextWrapping.Wrap,MaxWidth=340,Margin=new Thickness(0,8,0,0)});
  if(item.Kind=="Photos"&&item.Uri.IsFile)pane.Children.Add(B("Advanced…",()=>AdvancedPhotoEditor(item,Window.GetWindow(pane))));
  if(!Dialog("Edit media information",pane)||string.IsNullOrWhiteSpace(name.Text))return;
  prefs.MetadataOverrides[item.Location]=new[]{name.Text.Trim(),""};prefs.Save();if(current?.Location==item.Location)headline.Text=name.Text.Trim();Render();
 }
 async void CopyViewedPhoto(Entry item){
  try{var bitmap=await Task.Run(()=>Bitmap(File.ReadAllBytes(item.Uri.LocalPath)));Clipboard.SetImage(bitmap);status.Text=I18n.T("Image copied");}catch{status.Text=I18n.T("Cannot copy image");}
 }
 static (double lat,double lon)? ReadPhotoGPS(Entry item){
  try{
   using var stream=File.OpenRead(item.Uri.LocalPath);
   var decoder=BitmapDecoder.Create(stream,BitmapCreateOptions.PreservePixelFormat|BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
   if(decoder.Frames[0].Metadata is not BitmapMetadata metadata)return null;
   foreach(var root in new[]{"/app1/ifd/gps/","/ifd/gps/"}){
    try{
     double? Read(int tag){if(metadata.GetQuery(root+"{ushort="+tag+"}") is not ulong[] values||values.Length<3)return null;double Rational(ulong v){uint denominator=(uint)(v>>32);return denominator==0?double.NaN:(uint)v/(double)denominator;}return Rational(values[0])+Rational(values[1])/60+Rational(values[2])/3600;}
     var lat=Read(2);var lon=Read(4);if(!lat.HasValue||!lon.HasValue)continue;
     var latRef=metadata.GetQuery(root+"{ushort=1}")?.ToString()?.TrimEnd('\0');var lonRef=metadata.GetQuery(root+"{ushort=3}")?.ToString()?.TrimEnd('\0');
     if(string.Equals(latRef,"S",StringComparison.OrdinalIgnoreCase))lat=-lat;if(string.Equals(lonRef,"W",StringComparison.OrdinalIgnoreCase))lon=-lon;
     if(double.IsFinite(lat.Value)&&double.IsFinite(lon.Value)&&Math.Abs(lat.Value)<=90&&Math.Abs(lon.Value)<=180)return(lat.Value,lon.Value);
    }catch{}
   }
  }catch{}return null;
 }
 async void ViewPhotoCaptureLocation(Entry item){
  var coordinates=await Task.Run(()=>ReadPhotoGPS(item));
  if(coordinates is not { } point){PopupTheme.Show(this,I18n.T("This photo does not contain readable GPS coordinates."),I18n.T("No capture location"));return;}
  var query=FormattableString.Invariant($"{point.lat:F7},{point.lon:F7}");OpenExternalUrl("https://www.google.com/maps/search/?api=1&query="+Uri.EscapeDataString(query),msg=>status.Text=msg);
 }
 ContextMenu ViewedPhotoMenu(Entry item){
  var menu=new ContextMenu();
  void Add(string label,Action action,bool enabled=true){var row=new MenuItem{Header=I18n.T(label),IsEnabled=enabled};row.Click+=(_,_)=>action();menu.Items.Add(row);}
  Add("Copy image",()=>CopyViewedPhoto(item),item.Uri.IsFile);
  if(item.Uri.IsFile)Add("Copy file",()=>CopyMediaFile(item));
  Add(prefs.Favorites.Contains(item.Location)?"Remove from favorites":"Favorites",()=>{if(!prefs.Favorites.Add(item.Location))prefs.Favorites.Remove(item.Location);prefs.Save();Render();});
  menu.Items.Add(SavedCollectionMenu(item,"Add to saved playlist"));menu.Items.Add(new Separator());
  Add("Edit media information",()=>EditPhotoInformation(item));Add("View capture location",()=>ViewPhotoCaptureLocation(item),item.Uri.IsFile);if(item.Uri.IsFile)Add("Share file…",()=>ShareMediaFile(item));Add("Open file location",()=>RevealFile(item),item.Uri.IsFile);
  menu.Items.Add(new Separator());Add("Delete file from device",()=>TrashSong(item),item.Uri.IsFile);return menu;
 }
 ContextMenu ViewedVideoMenu(Entry item){
  var menu=new ContextMenu();
  void Add(string label,Action action,bool enabled=true){var row=new MenuItem{Header=I18n.T(label),IsEnabled=enabled};row.Click+=(_,_)=>action();menu.Items.Add(row);}
  void Sep()=>menu.Items.Add(new Separator());
  Add(player.IsPlaying?"Pause":"Play",Toggle);
  Add(prefs.Favorites.Contains(item.Location)?"Remove from favorites":"Favorites",()=>{if(!prefs.Favorites.Add(item.Location))prefs.Favorites.Remove(item.Location);prefs.Save();Render();});
  if(item.Kind=="Videos")menu.Items.Add(SavedCollectionMenu(item,"Add to saved playlist"));
  Sep();
  if(item.Uri.IsFile){
   Add("Share file…",()=>ShareMediaFile(item));
   Add("Copy file",()=>CopyMediaFile(item));
  }else Add("Copy stream URL",()=>{try{Clipboard.SetText(item.Uri.AbsoluteUri);}catch(Exception ex){status.Text=ex.Message;}});
  if(item.Kind=="Videos"){Add("Edit media information",()=>EditPhotoInformation(item));Add("Open file location",()=>RevealFile(item),item.Uri.IsFile);Sep();Add("Subtitles",SubtitleWindow);Add("Import subtitles",ImportSubtitle);}
  var sizing=new MenuItem{Header=I18n.T("Video sizing")};
  foreach(var (mode,label) in new[]{("fit","Fit video"),("fill","Fill video"),("stretch","Stretch video"),("original","Original size (100%)")}){
   var row=new MenuItem{Header=I18n.T(label),IsCheckable=true,IsChecked=videoSizing==mode};row.Click+=(_,_)=>{videoSizing=mode;ResetVideoView();};sizing.Items.Add(row);
  }
  menu.Items.Add(sizing);
  var audioTracks=player.AudioTrackDescription;
  if(audioTracks!=null&&audioTracks.Length>1){
   var audioMenu=new MenuItem{Header=L("Audio track","Kênh âm thanh")};
   foreach(var track in audioTracks){int trackId=track.Id;var row=new MenuItem{Header=string.IsNullOrWhiteSpace(track.Name)?($"Track {trackId}"):track.Name,IsCheckable=true,IsChecked=player.AudioTrack==trackId};row.Click+=(_,_)=>player.SetAudioTrack(trackId);audioMenu.Items.Add(row);}
   menu.Items.Add(audioMenu);
  }
  if(item.Uri.IsFile&&item.Kind=="Videos"){
   var rotation=new MenuItem{Header=L("Rotate video (experimental)","Xoay video (thử nghiệm)"),IsEnabled=castName.Length==0&&pipWindow==null&&player.IsSeekable};
   foreach(var value in new[]{(1,L("Rotate right 90°","Xoay phải 90°")),(-1,L("Rotate left 90°","Xoay trái 90°"))}){var turn=value.Item1;var row=new MenuItem{Header=value.Item2};row.Click+=(_,_)=>RotateLocalVideo(turn);rotation.Items.Add(row);}
   var reset=new MenuItem{Header=L("Reset rotation","Đặt lại góc xoay")};reset.Click+=(_,_)=>RotateLocalVideo(0,true);rotation.Items.Add(reset);menu.Items.Add(rotation);
  }
  Add(videoFocus?"Exit fullscreen":"Fullscreen",ToggleVideoFullscreen);Add("Picture in picture",TogglePiP,!videoFocus&&castName.Length==0);
  if(item.Uri.IsFile){Sep();Add("Delete file from device",()=>TrashSong(item));}return menu;
 }
 bool CanExportLyrics=>current?.Kind=="Music"&&(lyrics.Count>0||!string.IsNullOrWhiteSpace(plainLyrics));
 void ExportLyrics(bool timed,Window? owner=null){
  if(!CanExportLyrics||current==null||(timed&&lyrics.Count==0))return;
  string ext=timed?"lrc":"txt";
  var dialog=new SaveFileDialog{Title=I18n.T("Export lyrics"),FileName=Path.GetFileNameWithoutExtension(current.Name)+"."+ext,DefaultExt="."+ext,AddExtension=true,Filter=ext.ToUpperInvariant()+"|*."+ext,OverwritePrompt=true};
  if(dialog.ShowDialog(owner??this)!=true)return;
  try{File.WriteAllText(dialog.FileName,Library.CreditedLyrics(Library.ExportLyrics(lyrics,plainLyrics,timed,lyricOffset),timed,player.Length/1000.0),new UTF8Encoding(false));}
  catch(Exception ex){PopupTheme.Show(owner??this,ex.Message,I18n.T("Export lyrics"),MessageBoxButton.OK,MessageBoxImage.Error);}
 }
 static readonly Lazy<ControlTemplate> LyricItemTemplate=new(()=>(ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
  <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ListBoxItem">
   <Border x:Name="Row" Background="Transparent" CornerRadius="8" Padding="{TemplateBinding Padding}">
    <ContentPresenter x:Name="Body" Opacity=".42" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
   </Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Body" Property="Opacity" Value=".78"/><Setter TargetName="Row" Property="Background" Value="#12888888"/></Trigger>
    <Trigger Property="IsSelected" Value="True"><Setter TargetName="Body" Property="Opacity" Value="1"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate>
  """));
 void BuildLyrics(){
  lyricCard.Margin=new Thickness(12,0,0,0);lyricCard.CornerRadius=new CornerRadius(16);lyricCard.Background=Brushes.Transparent;lyricCard.BorderBrush=Brushes.Transparent;lyricCard.BorderThickness=new Thickness(0);lyricCard.Padding=new Thickness(12);
  var dock=new DockPanel();lyricCard.Child=dock;
  var head=new DockPanel{Margin=new Thickness(0,0,0,4)};DockPanel.SetDock(head,Dock.Top);dock.Children.Add(head);
  var expand=IconButton("list","Expand lyrics",()=>{lyricsExpanded=!lyricsExpanded;UpdateLyricsVisibility();});expand.Opacity=.72;DockPanel.SetDock(expand,Dock.Right);head.Children.Add(expand);head.Children.Add(new Border());
  var lyricMenu=new ContextMenu();void AddLyricMenu(string name,Action action){var entry=new MenuItem{Header=I18n.T(name)};entry.Click+=(_,_)=>action();lyricMenu.Items.Add(entry);}AddLyricMenu("Copy file",()=>{if(current is Entry item)CopyMediaFile(item);});var copyLyricMedia=(MenuItem)lyricMenu.Items[0];lyricMenu.Opened+=(_,_)=>copyLyricMedia.IsEnabled=current?.Uri.IsFile==true;AddLyricMenu("Find lyrics",()=>{if(current!=null)EditSong(current,true);});AddLyricMenu("Lyrics typography",ShowLyricTypography);var exportLrc=new MenuItem{Header=I18n.T("Export lyrics")+" (LRC)"};exportLrc.Click+=(_,_)=>ExportLyrics(true);lyricMenu.Items.Add(exportLrc);var exportTxt=new MenuItem{Header=I18n.T("Export lyrics")+" (TXT)"};exportTxt.Click+=(_,_)=>ExportLyrics(false);lyricMenu.Items.Add(exportTxt);lyricMenu.Opened+=(_,_)=>{exportLrc.IsEnabled=CanExportLyrics&&lyrics.Count>0;exportTxt.IsEnabled=CanExportLyrics;};AddLyricMenu("Lyrics −0.5s",()=>AdjustLyricTiming(-.5));AddLyricMenu("Lyrics +0.5s",()=>AdjustLyricTiming(.5));AddLyricMenu("Reset",()=>AdjustLyricTiming(0,true));var lyricTimingLabel=new MenuItem{IsEnabled=false};lyricMenu.Items.Add(lyricTimingLabel);lyricMenu.Opened+=(_,_)=>lyricTimingLabel.Header=TimingText(lyricOffset);lyricCard.ContextMenu=lyricMenu;
  var more=IconButton("more","Options",()=>{lyricMenu.PlacementTarget=lyricCard;lyricMenu.IsOpen=true;});more.Opacity=.72;DockPanel.SetDock(more,Dock.Right);head.Children.Insert(1,more);
  DockPanel.SetDock(compactSpectrum,Dock.Bottom);compactSpectrum.Margin=new Thickness(8,2,8,2);dock.Children.Add(compactSpectrum);
  var stack=new Grid();dock.Children.Add(stack);lyricEmpty.Text=I18n.T("No lyrics available");lyricEmpty.Foreground=mutedInk;lyricEmpty.Margin=new Thickness(0,0,0,8);lyricEmpty.VerticalAlignment=VerticalAlignment.Center;lyricEmpty.HorizontalAlignment=HorizontalAlignment.Center;lyricEmpty.TextWrapping=TextWrapping.Wrap;var emptyLyricsPanel=new StackPanel{VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center};emptyLyricsPanel.Children.Add(lyricEmpty);var findLyricsButton=B("Find lyrics",()=>{if(current!=null)EditSong(current,true);});emptyLyricsPanel.Children.Add(findLyricsButton);emptyLyricsPanel.Children.Add(B("Import lyrics",()=>{if(current!=null)ImportSongLyrics(current,SongTitle(current),SongArtist(current));}));emptyLyricsPanel.Children.Add(B("Copy AI lyrics prompt",()=>{if(current!=null)CopyLyricsPrompt(current,SongTitle(current),SongArtist(current));}));stack.Children.Add(emptyLyricsPanel);
  lyricList.Background=Brushes.Transparent;lyricList.Foreground=ink;lyricList.BorderThickness=new Thickness(0);lyricList.HorizontalContentAlignment=HorizontalAlignment.Stretch;ThinScroll(lyricList);ScrollViewer.SetCanContentScroll(lyricList,false);VirtualizingPanel.SetIsVirtualizing(lyricList,false);ScrollViewer.SetHorizontalScrollBarVisibility(lyricList,ScrollBarVisibility.Disabled);
  var lyricItemStyle=new Style(typeof(ListBoxItem));
  lyricItemStyle.Setters.Add(new Setter(Control.TemplateProperty,LyricItemTemplate.Value));
  lyricItemStyle.Setters.Add(new Setter(FrameworkElement.FocusVisualStyleProperty,null));
  lyricItemStyle.Setters.Add(new Setter(FrameworkElement.CursorProperty,System.Windows.Input.Cursors.Hand));
  lyricList.ItemContainerStyle=lyricItemStyle;
  lyricSmoothScroll=SmoothScrollBehavior.Attach(lyricList,()=>EffectsEnabled,CancelLyricScroll);
  lyricList.PreviewMouseLeftButtonUp+=(_,e)=>{if(e.OriginalSource is DependencyObject source&&ItemsControl.ContainerFromElement(lyricList,source) is ListBoxItem{Tag:int i})SeekLyric(i);};stack.Children.Add(lyricList);UpdateLyricsEmpty();
 }
 void UpdateLyricsVisibility(){bool show=lyricsShown&&current?.Kind=="Music";lyricCard.Visibility=show?Visibility.Visible:Visibility.Collapsed;lyricColumn.Width=show?new GridLength(lyricsExpanded?1.6:.95,GridUnitType.Star):new GridLength(0);UpdateSpectrumLayout();}
 FrameworkElement? transportTimelineRow,transportVolumeRow,transportArtistRow,transportNavigationRow,transportFunctionRow;
 void UpdateTransportRowSpacing(){double height=fullscreen?Math.Max(82,88*TransportHeightPreference(true)):Math.Max(92,98*TransportHeightPreference(false))-10;double innerHeight=height-10;double gap=Math.Max(0,(innerHeight-74)/3);double drop=Math.Min(10,gap*.82);if(transportNavigationRow!=null)transportNavigationRow.RenderTransform=new TranslateTransform(0,drop);if(transportFunctionRow!=null)transportFunctionRow.RenderTransform=new TranslateTransform(0,drop);double extra=Math.Max(0,height-88);if(transportTimelineRow!=null)transportTimelineRow.Margin=new Thickness(0,gap,0,0);if(transportVolumeRow!=null)transportVolumeRow.Margin=new Thickness(0,gap,0,0);if(transportArtistRow!=null)transportArtistRow.Margin=new Thickness(0,Math.Min(4,extra*.05),0,0);}
 static readonly Lazy<ControlTemplate> PlayDiscTemplate=new(()=>(ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
  <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
   <Border x:Name="Disc" CornerRadius="24" Background="{TemplateBinding Background}">
    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
   </Border>
   <ControlTemplate.Triggers>
    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Disc" Property="Opacity" Value=".88"/></Trigger>
    <Trigger Property="IsPressed" Value="True"><Setter TargetName="Disc" Property="Opacity" Value=".68"/></Trigger>
   </ControlTemplate.Triggers>
  </ControlTemplate>
  """));
 Border BuildTransport(){
  var container=new Border{Background=transportFill,CornerRadius=new CornerRadius(14),Margin=new Thickness(8,4,8,4),Padding=new Thickness(12,4,12,4),BorderBrush=transportBorder,BorderThickness=new Thickness(1)};
  container.PreviewMouseLeftButtonUp+=(_,e)=>{if(!e.Handled&&browserOpen&&current!=null&&!IsGestureControl(e.OriginalSource as DependencyObject)){ChangeSection("Now playing");}};
  var layout=new Grid{ClipToBounds=true};container.Child=layout;layout.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(210)});layout.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star)});layout.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(220)});
  var info=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
  var thumbClip=new RectangleGeometry(new Rect(0,0,48,48),8,8);thumbClip.Freeze();
  var thumb=new Grid{Width=48,Height=48,Margin=new Thickness(0,0,10,0),Clip=thumbClip,Cursor=System.Windows.Input.Cursors.Hand};
  thumb.Children.Add(new Border{CornerRadius=new CornerRadius(8),Background=artworkGradient,Child=Glyph("music",Brushes.White,20,1.65)});
  RenderOptions.SetBitmapScalingMode(miniCover,BitmapScalingMode.HighQuality);
  thumb.Children.Add(miniCover);
  thumb.Children.Add(new Border{CornerRadius=new CornerRadius(8),BorderBrush=transportBorder,BorderThickness=new Thickness(1),IsHitTestVisible=false});
  thumb.MouseLeftButtonUp+=(_,e)=>{if(current!=null&&browserOpen){e.Handled=true;ChangeSection("Now playing");}};
  info.Children.Add(thumb);
  var labels=new StackPanel{Width=112,VerticalAlignment=VerticalAlignment.Center};miniTitle.FontSize=12;miniTitle.FontWeight=FontWeights.SemiBold;miniTitle.Foreground=ink;miniTitle.TextTrimming=TextTrimming.CharacterEllipsis;miniArtist.FontSize=10.5;miniArtist.Foreground=mutedInk;miniArtist.TextTrimming=TextTrimming.CharacterEllipsis;labels.Children.Add(miniTitle);labels.Children.Add(miniArtist);transportArtistRow=miniArtist;info.Children.Add(labels);var favorite=IconButton("heart","Favorites",Favorite);favoriteControl=favorite;info.Children.Add(favorite);layout.Children.Add(info);
  var center=new StackPanel{VerticalAlignment=VerticalAlignment.Center};Grid.SetColumn(center,1);layout.Children.Add(center);var bar=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Center};
  bar.Children.Add(MakeShuffleButton());bar.Children.Add(IconButton("previous","Previous",Previous));
  transportPlay.Content=Glyph("play",accentInk,19);transportPlay.Width=48;transportPlay.Height=48;transportPlay.Background=playButtonGradient;transportPlay.Foreground=accentInk;transportPlay.Margin=new Thickness(5,0,5,0);transportPlay.Cursor=System.Windows.Input.Cursors.Hand;transportPlay.FocusVisualStyle=null;transportPlay.ToolTip=I18n.T("Play / Pause");
  transportPlay.Template=PlayDiscTemplate.Value;
  transportPlay.Click+=(_,_)=>{if(currentMode=="photo"){if(SlideshowActive)StopSlideshow();else SlideshowOptions();}else Toggle();};bar.Children.Add(transportPlay);
  bar.Children.Add(IconButton("next","Next",Next));bar.Children.Add(MakeRepeatButton());bar.MinHeight=48;transportNavigationRow=bar;center.Children.Add(bar);
  var timeline=new DockPanel{MinHeight=26};transportTimelineRow=timeline;var elapsedLabel=new TextBlock{Text="00:00",Foreground=mutedInk,FontSize=10.5,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(2,0,5,0)};elapsedClock=elapsedLabel;DockPanel.SetDock(elapsedLabel,Dock.Left);timeline.Children.Add(elapsedLabel);time.Text="−00:00";time.Foreground=mutedInk;time.FontSize=10.5;time.VerticalAlignment=VerticalAlignment.Center;time.Margin=new Thickness(5,0,2,0);DockPanel.SetDock(time,Dock.Right);timeline.Children.Add(time);seek.Margin=new Thickness(2,2,2,2);StyleMacSlider(seek);seek.IsMoveToPointEnabled=true;seek.ValueChanged+=(_,_)=>{if(!updating&&player.IsSeekable&&player.Length>0)SeekTo(seek.Value*player.Length/1000.0);};timeline.Children.Add(seek);center.Children.Add(timeline);
  transportToolsColumn=layout.ColumnDefinitions[2];var right=new StackPanel{VerticalAlignment=VerticalAlignment.Center};Grid.SetColumn(right,2);layout.Children.Add(right);var row=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};var more=IconButton("more","Options",()=>{});var menu=new ContextMenu();void Item(string name,Action action){var item=new MenuItem{Header=I18n.T(name)};item.Click+=(_,_)=>action();menu.Items.Add(item);}Item("Stop",Stop);Item("Always on top",()=>{prefs.AlwaysOnTop=!prefs.AlwaysOnTop;Topmost=prefs.AlwaysOnTop;prefs.Save();});Item("Play this video at startup",()=>{if(current is Entry item&&item.Kind=="Videos"&&item.Uri.IsFile){prefs.StartupVideo=prefs.StartupVideo?.Location==item.Location?null:item;prefs.Save();status.Text=I18n.T(prefs.StartupVideo!=null?"Play this video at startup":"Remove startup video");}});Item("Slideshow",SlideshowOptions);Item("Choose background music…",ChoosePhotoMusic);Item("Cast / AirPlay",ShowCastDevices);Item("Picture in picture",TogglePiP);Item("Zoom in",()=>{if(currentMode=="video")SetVideoZoom(videoZoom*1.25);else SetPhotoZoom(photoScale.ScaleX*1.25);});Item("Zoom out",()=>{if(currentMode=="video")SetVideoZoom(videoZoom/1.25);else SetPhotoZoom(photoScale.ScaleX/1.25);});Item("Reset view",()=>{ResetPhotoView();ResetVideoView();});Item("Rotate left",()=>RotatePhoto(-90));Item("Rotate right",()=>RotatePhoto(90));Item("Subtitles",SubtitleWindow);Item("Lyrics",()=>{if(current?.Kind=="Music"){lyricsShown=!lyricsShown;UpdateLyricsVisibility();}});Item("Import subtitles",()=>{if(current?.Kind=="Videos"){var f=new OpenFileDialog{Filter=I18n.T("Subtitles")+"|*.srt;*.ass;*.ssa;*.vtt;*.sub"};if(f.ShowDialog()==true)Attach(f.FileName);}});Item("Audio output settings",()=>{OpenExternalUrl("ms-settings:sound",msg=>status.Text=msg);});var speedMenu=new MenuItem{Header=I18n.T("Speed")};foreach(float value in new[]{.5f,.75f,1f,1.25f,1.5f,2f}){float selected=value;var choice=new MenuItem{Header=value.ToString("0.##")+"×",IsCheckable=true,IsChecked=value==1};choice.Click+=(_,_)=>{player.SetRate(selected);foreach(MenuItem option in speedMenu.Items)option.IsChecked=ReferenceEquals(option,choice);};speedMenu.Items.Add(choice);}menu.Items.Add(speedMenu);more.Click+=(_,_)=>{menu.PlacementTarget=more;menu.IsOpen=true;};
  var captions=IconButton("cc","Subtitles",SubtitleWindow);ccControl=captions;row.Children.Add(captions);var sizing=IconButton("aspect","Video sizing",()=>{});sizing.Click+=(_,_)=>ShowSizingMenu(sizing);aspectControl=sizing;row.Children.Add(sizing);var pip=IconButton("pip","Picture in picture",TogglePiP);pipControl=pip;row.Children.Add(pip);var cast=IconButton("cast","Cast / AirPlay",ShowCastDevices);castControl=cast;row.Children.Add(cast);var timer=IconButton("timer","Sleep timer",ShowSleepTimer);sleepButtons.Add(timer);row.Children.Add(timer);row.Children.Add(more);var full=IconButton("full","Fullscreen",FullScreen);row.Children.Add(full);var browse=IconButton("rectangle","Show media list",()=>{if(section=="Home")ChangeSection("Now playing");else{expandedPlayer=!expandedPlayer;ResizeBrowser(true);}});browseControl=browse;row.Children.Insert(row.Children.Count-1,browse);fullControl=full;row.MinHeight=48;transportFunctionRow=row;right.Children.Add(row);var vr=new DockPanel{MinHeight=26};transportVolumeRow=vr;var mute=IconButton("volume","Mute",ToggleMute);DockPanel.SetDock(mute,Dock.Left);vr.Children.Add(mute);volume.Width=Double.NaN;volume.Margin=new Thickness(4);StyleMacSlider(volume);muteControl=mute;volume.ValueChanged+=(_,_)=>ApplyVolume();vr.Children.Add(volume);right.Children.Add(vr);return container;
 }

 // Windows equivalents of macOS display assertions and the player sleep timer.
 [DllImport("kernel32.dll")]static extern uint SetThreadExecutionState(uint flags);
 [DllImport("user32.dll",SetLastError=true)]static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint msg,UIntPtr wParam,IntPtr lParam,uint flags,uint timeout,out UIntPtr result);
 const uint PowerContinuous=0x80000000,PowerSystem=1,PowerDisplay=2;
 uint requestedPower;
 bool powerRequestActive;
 DateTime? sleepDeadline;
 string sleepAction="stop";
 readonly List<Button> sleepButtons=new();
 void ReleasePowerRequest(){SetThreadExecutionState(PowerContinuous);requestedPower=0;powerRequestActive=false;}
 void UpdateSleepAndPower(){
  bool playingVideo=currentMode=="video"&&player.IsPlaying;
  bool playingPhoto=currentMode=="photo"&&SlideshowActive;
  bool playingMusic=currentMode=="music"&&player.IsPlaying||currentMode=="photo"&&backgroundPlayer?.IsPlaying==true;
  bool display=prefs.KeepDisplayAwake&&(playingVideo||playingPhoto||prefs.KeepDisplayAwakeForMusic&&playingMusic);
  uint flags=(display?PowerDisplay:0u)|(sleepDeadline!=null?PowerSystem:0u);
  if(flags!=requestedPower){var result=SetThreadExecutionState(PowerContinuous|flags);if(result!=0){requestedPower=flags;powerRequestActive=display;}}
  if(sleepDeadline is DateTime deadline&&DateTime.UtcNow>=deadline){
   string action=sleepAction;sleepDeadline=null;Stop();ReleasePowerRequest();
   if(action=="display")try{SendMessageTimeout(new IntPtr(0xffff),0x0112,new UIntPtr(0xF170),new IntPtr(2),2,1000,out _);}catch(Exception ex){status.Text=ex.Message;}
   if(action=="shutdown")try{Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"shutdown.exe"),"/s /t 0"){UseShellExecute=false,CreateNoWindow=true});}catch(Exception ex){status.Text=ex.Message;}
  }
  foreach(var button in sleepButtons){
   bool active=sleepDeadline!=null;
   if(!Equals(button.Tag,active)){button.Tag=active;button.Content=Glyph("timer",active?accent:ink);}
   button.ToolTip=I18n.T("Sleep timer")+(sleepDeadline is DateTime end?" · "+Time((long)Math.Max(0,(end-DateTime.UtcNow).TotalMilliseconds)):"");
  }
 }
 void ShowSleepTimer(){
  var content=new StackPanel{Width=300};
  if(sleepDeadline is DateTime deadline){
   var countdown=new TextBlock{FontSize=30,Foreground=accent,FontWeight=FontWeights.SemiBold,Margin=new Thickness(0,0,0,8)};
   content.Children.Add(countdown);
   content.Children.Add(new TextBlock{Text=I18n.T(sleepAction=="display"?"Turn off display":sleepAction=="shutdown"?"Shut down Windows":"Stop playback")});
   content.Children.Add(B("Cancel timer",()=>{sleepDeadline=null;UpdateSleepAndPower();if(Window.GetWindow(content) is Window w)w.Close();}));
   var timer=new DispatcherTimer{Interval=TimeSpan.FromSeconds(1)};
   void Tick(){countdown.Text=Time((long)Math.Max(0,(deadline-DateTime.UtcNow).TotalMilliseconds));}
   timer.Tick+=(_,_)=>Tick();Tick();timer.Start();try{Dialog("Sleep timer",content);}finally{timer.Stop();}return;
  }
  var duration=new TextBox{Text="30",Width=80,Margin=new Thickness(4),HorizontalAlignment=HorizontalAlignment.Left,Foreground=ink,Background=panel};
  var presets=new WrapPanel();foreach(int value in new[]{15,30,60,90}){int minutes=value;presets.Children.Add(B(value+"m",()=>duration.Text=minutes.ToString()));}
  content.Children.Add(presets);content.Children.Add(new TextBlock{Text=I18n.T("minutes")+" (1–720)"});content.Children.Add(duration);
  content.Children.Add(new TextBlock{Text=I18n.T("When time ends"),Margin=new Thickness(0,8,0,4)});
  var stop=new RadioButton{Content=I18n.T("Stop playback"),IsChecked=true,Foreground=ink,Margin=new Thickness(4)};
  var display=new RadioButton{Content=I18n.T("Turn off display"),Foreground=ink,Margin=new Thickness(4)};
  var shutdown=new RadioButton{Content=I18n.T("Shut down Windows"),Foreground=ink,Margin=new Thickness(4)};
  content.Children.Add(stop);content.Children.Add(display);content.Children.Add(shutdown);content.Children.Add(new Separator{Margin=new Thickness(0,10,0,10)});
  var keep=new CheckBox{Content=I18n.T("Keep display awake while playing"),Foreground=ink,IsChecked=prefs.KeepDisplayAwake,Margin=new Thickness(4)};
  var music=new CheckBox{Content=I18n.T("Also while playing music"),Foreground=ink,IsChecked=prefs.KeepDisplayAwakeForMusic,IsEnabled=prefs.KeepDisplayAwake,Margin=new Thickness(4)};
  keep.Checked+=(_,_)=>music.IsEnabled=true;keep.Unchecked+=(_,_)=>music.IsEnabled=false;content.Children.Add(keep);content.Children.Add(music);
  content.Children.Add(new TextBlock{Text=I18n.T(powerRequestActive?"Player is keeping display awake":"Player is not keeping display awake"),Foreground=mutedInk,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(4)});
  if(!Dialog("Sleep timer",content))return;
  prefs.KeepDisplayAwake=keep.IsChecked==true;prefs.KeepDisplayAwakeForMusic=music.IsChecked==true;prefs.Save();
  if(!int.TryParse(duration.Text,out int minutesValue)||minutesValue<1||minutesValue>720){PopupTheme.Show(this,I18n.T("Enter a number from 1 to 720"));return;}
  if(shutdown.IsChecked==true&&PopupTheme.Show(this,I18n.T("Shut down Windows when the timer ends? Save open documents first."),I18n.T("Schedule shutdown"),MessageBoxButton.YesNo,MessageBoxImage.Warning)!=MessageBoxResult.Yes)return;
  sleepAction=shutdown.IsChecked==true?"shutdown":display.IsChecked==true?"display":"stop";
  sleepDeadline=DateTime.UtcNow.AddMinutes(minutesValue);UpdateSleepAndPower();
 }
 TextBlock? elapsedClock;
 Button? castControl,browseControl,fullControl,muteControl,favoriteControl,ccControl,aspectControl,pipControl; NAudio.CoreAudioApi.MMDevice? sysAudioDevice;bool syncingSystemVolume,sysAudioMuted;double lastUnmutedVolume=80;int photoLoadGen;DispatcherTimer? photoPrefsSaveTimer;
 ColumnDefinition? transportToolsColumn;
 void ShowSizingMenu(Button anchor){var menu=new ContextMenu{Background=panel,Foreground=ink};foreach(var (key,label) in new[]{("fit","Fit video"),("fill","Fill video"),("stretch","Stretch video"),("original","Original size (100%)")}){var mode=key;var item=new MenuItem{Header=I18n.T(label),IsCheckable=true,IsChecked=videoSizing==key};item.Click+=(_,_)=>{videoSizing=mode;ResetVideoView();};menu.Items.Add(item);}menu.PlacementTarget=anchor;menu.IsOpen=true;}
 void UpdateTransportGlyphs(){
  void Update(Button? button,string icon,Brush color,bool enabled=true){if(button==null)return;button.Visibility=enabled?Visibility.Visible:Visibility.Collapsed;var tag=icon+":"+ReferenceEquals(color,accent);if(!Equals(button.Tag,tag)){button.Tag=tag;button.Content=Glyph(icon,color);}}
  Update(castControl,"cast",TvOutputActive?accent:ink,current!=null||TvOutputActive);Update(browseControl,expandedPlayer?"split":"rectangle",ink,current!=null);Update(fullControl,videoFocus||photoFocus||fullscreen?"unfull":"full",ink);Update(muteControl,sysAudioMuted||volume.Value<=0?"mute":"volume",ink);Update(favoriteControl,current!=null&&prefs.Favorites.Contains(current.Location)?"heartfill":"heart",current!=null&&prefs.Favorites.Contains(current.Location)?accent:ink,current!=null);
  Update(ccControl,"cc",ink,current?.Kind=="Videos");Update(aspectControl,"aspect",ink,currentMode=="video");Update(pipControl,"pip",pipWindow!=null?accent:ink,currentMode=="video");
  if(transportToolsColumn!=null)transportToolsColumn.Width=new GridLength(currentMode=="video"?292:180);
  seek.IsEnabled=current!=null&&player.IsSeekable&&player.Length>0;
 }
 void Mode(string mode){if(fullscreen&&mode!="music")ExitMusicFullscreen();if(mode!="photo"){StopSlideshow();if(photoFocus)ExitPhotoFullscreen();}if(mode!="video"&&pipWindow!=null)ClosePiP();if(mode!="video"&&videoFocus)ToggleVideoFullscreen();currentMode=mode;if(mode!="video"&&video.MediaPlayer!=null)video.MediaPlayer=null;video.Visibility=mode=="video"?Visibility.Visible:Visibility.Collapsed;videoSubtitleActions.Visibility=Visibility.Collapsed;musicFaces.Visibility=mode=="music"?Visibility.Visible:Visibility.Collapsed;UpdateLyricsVisibility();ResizeBrowser(false);}
 static List<string> DefaultFolders(){var p=new[]{Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),Environment.GetFolderPath(Environment.SpecialFolder.MyMusic),Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Downloads")};return p.Where(Directory.Exists).Distinct().ToList();}
 bool metadataScanning;readonly Dictionary<string,DateTime> metadataAttempts=new();
 bool musicTagsBusy;DateTime nextMusicTagCheck=DateTime.MinValue;
 readonly Dictionary<string,string> musicTagAttempts=new();
 bool MusicTagIdle()=>!closing&&!player.IsPlaying&&!startupPausePending&&castName.Length==0&&!slideshowTimer.IsEnabled&&Stopwatch.GetElapsedTime(lastLibraryScroll).TotalMilliseconds>500;
 async Task WriteIdleMusicTags(){
  if(!prefs.EmbedMusicMetadata||!MusicTagIdle()||musicTagsBusy||DateTime.UtcNow<nextMusicTagCheck||Environment.GetEnvironmentVariable("CI")=="true")return;
  nextMusicTagCheck=DateTime.UtcNow.AddSeconds(8);musicTagsBusy=true;
  try{
   foreach(var item in library.Concat(queue).Where(e=>e.Kind=="Music"&&e.Uri.IsFile&&MediaVisible(e)).DistinctBy(e=>e.Location).ToArray()){
    if(current?.Location==item.Location||backgroundPlayer?.IsPlaying==true)continue;
    var pair=SavedSong(item)??Array.Empty<string>();
    var selection=prefs.SelectedLyrics.GetValueOrDefault(item.Location)??prefs.AutomaticLyrics.GetValueOrDefault(item.Location);
    var artPath=SongArtwork.EmbeddedSource(item.Location);
    var signature=string.Join("|",pair)+"|"+selection?.Result.Id+"|"+selection?.Timed+"|"+artPath;
    if(musicTagAttempts.GetValueOrDefault(item.Location)==signature)continue;
    musicTagAttempts[item.Location]=signature;
    if(pair.Length==0&&selection==null&&artPath==null)continue;
    var path=item.Uri.LocalPath;
    var temp=await Task.Run(()=>StageMusicTags(path,pair,selection,artPath));
    if(temp!=null){
     try{
      if(!prefs.EmbedMusicMetadata||!MusicTagIdle()||current?.Location==item.Location||backgroundPlayer?.IsPlaying==true||!MediaVisible(item)){musicTagAttempts.Remove(item.Location);return;}
      var info=new FileInfo(path);
      if(info.Length!=temp.Value.size||info.LastWriteTimeUtc!=temp.Value.modified)throw new IOException("Original changed during tag preparation");
      File.Replace(temp.Value.path,path,null);
      DebugEvent("music tags saved "+Path.GetExtension(path));
     }finally{if(File.Exists(temp.Value.path))File.Delete(temp.Value.path);}
    }
    return;
   }
  }catch(Exception ex){DebugEvent("music tags skipped: "+ex.GetType().Name);}
  finally{musicTagsBusy=false;}
 }
 static (string path,long size,DateTime modified)? StageMusicTags(string path,string[] pair,SelectedLyric? selection,string? artwork){
  var ext=Path.GetExtension(path).ToLowerInvariant();
  if(ext is not (".mp3" or ".flac" or ".m4a" or ".ogg" or ".opus"))return null;
  var info=new FileInfo(path);if(!info.Exists||info.Length<=0||info.Length>96L*1024*1024||(info.Attributes&(FileAttributes.ReadOnly|FileAttributes.ReparsePoint))!=0)return null;
  var size=info.Length;var modified=info.LastWriteTimeUtc;
  var temp=Path.Combine(info.DirectoryName!,".omp-tags-"+Guid.NewGuid().ToString("N")+ext);
  bool keep=false;
  try{
   File.Copy(path,temp);
   using(var file=TagLib.File.Create(temp)){
    var tag=file.Tag;bool changed=false;
    if(pair.Length>0&&string.IsNullOrWhiteSpace(tag.Title)&&!string.IsNullOrWhiteSpace(pair[0])){tag.Title=pair[0];changed=true;}
    if(pair.Length>1&&tag.Performers.All(string.IsNullOrWhiteSpace)&&!string.IsNullOrWhiteSpace(pair[1])){tag.Performers=new[]{pair[1]};changed=true;}
    if(selection!=null&&string.IsNullOrWhiteSpace(tag.Album)&&!string.IsNullOrWhiteSpace(selection.Result.Album)){tag.Album=selection.Result.Album;changed=true;}
    if(selection!=null&&string.IsNullOrWhiteSpace(tag.Lyrics)){
     var lyricsText=selection.Timed?selection.Result.Synced:selection.Result.DisplayText;
     if(!string.IsNullOrWhiteSpace(lyricsText)&&Encoding.UTF8.GetByteCount(lyricsText)<512*1024){tag.Lyrics=lyricsText;changed=true;}
    }
    if(artwork!=null&&tag.Pictures.Length==0&&File.Exists(artwork)&&new FileInfo(artwork).Length<4*1024*1024){
     var data=File.ReadAllBytes(artwork);var picture=new TagLib.Picture(new TagLib.ByteVector(data)){MimeType="image/png",Type=TagLib.PictureType.FrontCover,Description="Cover"};
     tag.Pictures=new TagLib.IPicture[]{picture};changed=true;
    }
    if(!changed)return null;
    file.Save();
   }
   using(var check=TagLib.File.Create(temp)){if(check.Properties.Duration.TotalSeconds<=0)throw new IOException("Invalid tagged output");}
   keep=true;return(temp,size,modified);
  }finally{if(!keep&&File.Exists(temp))File.Delete(temp);}
 }
 CancellationTokenSource? warmup;
 long lastLibraryScroll;
 async Task WaitLibraryIdle(CancellationToken token){while(Stopwatch.GetElapsedTime(lastLibraryScroll).TotalMilliseconds<200)await Task.Delay(60,token);}
 async Task RestoreLibraryIndex(){var roots=prefs.Folders?.ToArray()??[];var excluded=prefs.HiddenFolders.ToArray();var snap=await Task.Run(()=>LibraryDiskIndex.Load(roots,excluded));if(closing||!roots.SequenceEqual(prefs.Folders??[])||!excluded.SequenceEqual(prefs.HiddenFolders))return;if(snap!=null&&library.Count==0){foreach(var pair in snap.Facts)fileFacts[pair.Key]=(pair.Value.Size,pair.Value.Modified.ToLocalTime());library.AddRange(snap.Entries);Render();WarmLibrary();}await Scan();}
 async void WarmLibrary(){warmup?.Cancel();warmup=new();var token=warmup.Token;try{foreach(var e in library.Where(x=>x.Kind is "Music" or "Videos" or "Photos").ToArray()){if(closing||token.IsCancellationRequested)return;await WaitLibraryIdle(token);await MediaThumbnail.Get(e);await Task.Delay(20,token);}}catch(OperationCanceledException){}catch{}finally{if(warmup?.Token==token){warmup.Dispose();warmup=null;}}}
 // Only remove entries when the file is confirmed absent in an accessible directory.
 static bool ConfirmedMissing(Entry item){
  if(!item.Uri.IsFile)return false;
  var path=item.Uri.LocalPath;
  try{_=File.GetAttributes(path);return false;}
  catch(FileNotFoundException){}catch(DirectoryNotFoundException){}catch{return false;}
  try{var parent=Path.GetDirectoryName(path);if(string.IsNullOrEmpty(parent))return false;
   return !Directory.EnumerateFileSystemEntries(parent).Any(name=>string.Equals(Path.GetFileName(name),Path.GetFileName(path),StringComparison.OrdinalIgnoreCase));
  }catch{return false;}
 }
 void PruneMissingLocal(HashSet<string> ids){
  if(ids.Count==0)return;
  bool Missing(Entry e)=>ids.Contains(e.Location);
  if(pendingTrack is Entry pending&&Missing(pending))CancelTrackTransition();
  if(current is Entry active&&Missing(active)){Stop();media?.Dispose();media=null;}
  if(prefs.SlideshowMusic.Any(Missing)){StopPhotoMusic();prefs.SlideshowMusic.RemoveAll(e=>Missing(e));}
  library.RemoveAll(e=>Missing(e));queue.RemoveAll(e=>Missing(e));history.RemoveAll(e=>Missing(e));
  playbackList.RemoveAll(e=>Missing(e));playedBack.RemoveAll(e=>Missing(e));playedForward.RemoveAll(e=>Missing(e));
  prefs.History.RemoveAll(e=>Missing(e));foreach(var collection in prefs.Collections)collection.Entries.RemoveAll(e=>Missing(e));
  prefs.Favorites.ExceptWith(ids);chosenIds.ExceptWith(ids);
  if(prefs.StartupVideo is Entry pinned&&Missing(pinned))prefs.StartupVideo=null;
  if(prefs.LastSession is Entry last&&Missing(last)){prefs.LastSession=null;prefs.LastSessionPosition=0;}
  foreach(var id in ids){prefs.Resume.Remove(id);fileFacts.Remove(id);MediaThumbnail.Invalidate(id);}
  prefs.Save();Render();status.Text=I18n.T("Removed from playlist");
 }
 bool SkipMissingLocal(Entry item){
  if(!ConfirmedMissing(item))return false;
  var rows=(explicitPlaybackList?playbackList:library.Concat(queue)).Where(e=>(mixedPlaybackList||e.Kind==item.Kind)&&MediaVisible(e)).DistinctBy(e=>e.Location).ToList();
  int index=rows.FindIndex(e=>e.Location==item.Location);
  var following=index>=0?rows.Skip(index+1):Enumerable.Empty<Entry>();
  if(prefs.RepeatMode==RepeatMode.All&&index>0)following=following.Concat(rows.Take(index));
  var next=following.FirstOrDefault(e=>(e.Kind!="IPTV / Streams"||SourceAccepted(e))&&(!e.Uri.IsFile||File.Exists(e.Uri.LocalPath)));
  PruneMissingLocal(new HashSet<string>{item.Location});CancelTrackTransition();
  if(next!=null)PlayNow(next);
  return true;
 }
 async Task Scan(){scan?.Cancel();scan=new();var token=scan.Token;var dirs=prefs.Folders?.ToArray()??[];var excluded=prefs.HiddenFolders.ToArray();var mtpSources=prefs.MtpFolders.Where(x=>!prefs.DisabledMtpFolders.Contains(x.Key)).ToArray();var priorLibrary=library.ToArray();status.Text=I18n.T("Scanning library…");var remembered=library.Concat(queue).Concat(history).Concat(playbackList).Concat(prefs.History).Concat(prefs.Collections.SelectMany(c=>c.Entries)).Concat(prefs.SlideshowMusic).Concat(new[]{current,prefs.StartupVideo,prefs.LastSession}.OfType<Entry>()).DistinctBy(e=>e.Location).ToArray();var result=await Task.Run(()=>{var reachable=new List<string>();var offlineRoots=new List<string>();foreach(var dir in dirs){if(LanShareHelper.IsUncPath(dir)){if(LanShareHelper.IsDirectoryReachableAsync(dir,2500,token).GetAwaiter().GetResult())reachable.Add(dir);else offlineRoots.Add(dir);}else if(Directory.Exists(dir))reachable.Add(dir);else if(LanShareHelper.IsRemovableOrNetworkPath(dir))offlineRoots.Add(dir);}var entries=Library.Scan(reachable,excluded);foreach(var off in offlineRoots){foreach(var kept in priorLibrary.Where(e=>e.Uri.IsFile&&Library.IsWithinFolder(e.Uri,off)))entries.Add(kept);}var facts=new Dictionary<string,LibraryDiskIndex.Fact>();foreach(var e in entries)if(e.Uri.IsFile)facts[e.Location]=LibraryDiskIndex.ReadFact(e);if(mtpSources.Length>0&&Environment.GetEnvironmentVariable("CI")!="true"){var connectedIds=WpdMtpService.ListDevices().Select(d=>d.DeviceId).ToHashSet(StringComparer.OrdinalIgnoreCase);foreach(var src in mtpSources){if(token.IsCancellationRequested)break;if(connectedIds.Contains(src.DeviceId)){foreach(var (entry,size) in WpdMtpService.ScanFolder(src,token)){entries.Add(entry);facts[entry.Location]=new LibraryDiskIndex.Fact(size,DateTime.UtcNow);}}else{foreach(var kept in priorLibrary.Where(e=>MtpUri.IsMtp(e.Location)&&MtpUri.TryParse(e.Location,out var devId,out _,out _)&&devId.Equals(src.DeviceId,StringComparison.OrdinalIgnoreCase))){entries.Add(kept);facts[kept.Location]=new LibraryDiskIndex.Fact(0,DateTime.MinValue);}}}}entries=entries.DistinctBy(e=>e.Location).ToList();var foundIds=entries.Select(e=>e.Location).ToHashSet();var missing=remembered.Where(e=>!foundIds.Contains(e.Location)&&ConfirmedMissing(e)).Select(e=>e.Location).ToHashSet();return (snapshot:new LibraryDiskIndex.Snapshot(dirs.OrderBy(x=>x).ToArray(),excluded.OrderBy(x=>x).ToArray(),entries,facts),missing);});if(token.IsCancellationRequested||closing)return;var snapshot=result.snapshot;var found=snapshot.Entries;var changed=!library.SequenceEqual(found)||fileFacts.Count!=snapshot.Facts.Count||snapshot.Facts.Any(p=>!fileFacts.TryGetValue(p.Key,out var old)||old.size!=p.Value.Size||old.date!=p.Value.Modified.ToLocalTime());if(changed){foreach(var pair in fileFacts)if(!snapshot.Facts.TryGetValue(pair.Key,out var fact)||pair.Value.size!=fact.Size||pair.Value.date!=fact.Modified.ToLocalTime())MediaThumbnail.Invalidate(pair.Key);fileFacts.Clear();foreach(var pair in snapshot.Facts)fileFacts[pair.Key]=(pair.Value.Size,pair.Value.Modified.ToLocalTime());library.Clear();library.AddRange(found);Render();}PruneMissingLocal(result.missing);scan?.Cancel();if(changed||warmup==null)WarmLibrary();if(changed)_=Task.Run(()=>{LibraryDiskIndex.Save(snapshot);MediaThumbnail.Prune();});status.Text=I18n.T("Library: {0} items",found.Count);_=EnrichLibrary();}
 async Task EnrichLibrary(){
  if(metadataScanning||!prefs.Online||closing||Environment.GetEnvironmentVariable("CI")=="true")return;
  metadataScanning=true;
  try{
   foreach(var e in library.Where(e=>e.Kind=="Music"&&e.Uri.IsFile&&(!metadataAttempts.TryGetValue(e.Location,out var last)||(DateTime.UtcNow-last).TotalHours>=1)).Take(6).ToArray()){
    if(closing||!prefs.Online)return;metadataAttempts[e.Location]=DateTime.UtcNow;
    var tags=await Task.Run(()=>{string title=Path.GetFileNameWithoutExtension(e.Uri.LocalPath),artist="",album="";double duration=0;try{using var tag=TagLib.File.Create(e.Uri.LocalPath);title=tag.Tag.Title??title;artist=string.Join(", ",tag.Tag.Performers);album=tag.Tag.Album??"";duration=tag.Properties.Duration.TotalSeconds;}catch{}return(title,artist,album,duration);});
    if(closing||!prefs.Online)return;
    string title=LyricsLookup.Repair(tags.title),artist=LyricsLookup.Repair(tags.artist);
    if(SavedSong(e) is string[] saved&&saved.Length==2){title=saved[0];artist=saved[1];}
    if(!prefs.MetadataOverrides.ContainsKey(e.Location)&&!prefs.ResolvedSongs.ContainsKey(e.Location)){
     var match=await LyricsLookup.Find(title,e.Name,artist,tags.album,tags.duration,CancellationToken.None);
     if(closing||!prefs.Online)return;
     if(match is JsonElement row&&LyricsLookup.Canonical(title,e.Name,artist,tags.duration,row) is string[] pair&&!prefs.MetadataOverrides.ContainsKey(e.Location)){title=pair[0];artist=pair[1];prefs.ResolvedSongs[e.Location]=pair;prefs.Save();if(current?.Location==e.Location){headline.Text=title;artistLabel.Text=artist;}UpdateVisibleSong(e);}
    }
    if(prefs.EmbedMusicMetadata&&!prefs.SelectedLyrics.ContainsKey(e.Location)&&!prefs.AutomaticLyrics.ContainsKey(e.Location)){
     var match=await LyricsLookup.Find(title,e.Name,artist,tags.album,tags.duration,CancellationToken.None);
     if(closing||!prefs.Online)return;
     if(match is JsonElement row&&LyricsLookup.Canonical(title,e.Name,artist,tags.duration,row)!=null){
      var actual=LyricsLookup.Duration(row);var ts=LyricsLookup.TitleSimilarity(LyricsLookup.Titles(title,e.Name,artist),row.Text("trackName"));var ars=LyricsLookup.ArtistSimilarity(artist,row.Text("artistName"));
      var synced=row.Text("syncedLyrics");var plain=row.Text("plainLyrics");bool timed=Library.Lrc(synced).Count>0&&LyricsLookup.DurationCompatible(tags.duration,actual,ts,ars);
      if(!prefs.SelectedLyrics.ContainsKey(e.Location)&&!prefs.AutomaticLyrics.ContainsKey(e.Location)&&(timed||!string.IsNullOrWhiteSpace(plain))){
       prefs.AutomaticLyrics[e.Location]=new SelectedLyric(new ManualLyric(row.Text("id"),row.Text("trackName"),row.Text("artistName"),row.Text("albumName"),actual,synced,plain),timed);prefs.Save();
      }
     }
    }
    if(await Task.Run(()=>SongArtwork.Load(e.Location))==null){var art=await OnlineCover.Find(title,artist,e.Name,CancellationToken.None);if(closing||!prefs.Online)return;if(art!=null){SongArtwork.Save(e.Location,art);if(current?.Location==e.Location&&cover.Source==null)cover.Source=art;UpdateVisibleSong(e,art);}}
    await Task.Delay(1500);
   }
  }catch{}finally{metadataScanning=false;}
 }
 bool FolderVisible(string path)=>!prefs.HiddenFolders.Contains(path,StringComparer.OrdinalIgnoreCase);
 bool MediaVisible(Entry item)=>!item.Uri.IsFile||!prefs.HiddenFolders.Any(root=>item.Uri.LocalPath.StartsWith(Path.TrimEndingDirectorySeparator(root)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase));
 void ManageFolders()=>ShowEnhancedManageFolders();
 void ChooseFolders(){var dialog=new OpenFolderDialog{Multiselect=true,Title=I18n.T("Choose local media folders")};if(dialog.ShowDialog()==true){prefs.Folders=(prefs.Folders??[]).Concat(dialog.FolderNames).Distinct(StringComparer.OrdinalIgnoreCase).ToList();prefs.Save();_=Scan();}}
 (long size,DateTime date) Facts(Entry e){if(fileFacts.TryGetValue(e.Location,out var found))return found;try{if(e.Uri.IsFile){var info=new FileInfo(e.Uri.LocalPath);found=(info.Length,info.LastWriteTime);}}catch{}if(fileFacts.Count>35000)fileFacts.Clear();fileFacts[e.Location]=found;return found;}
 static string SizeLabel(long n)=>n>=1073741824?$"{n/1073741824.0:0.#} GB":n>=1048576?$"{n/1048576.0:0.#} MB":$"{n/1024.0:0.#} KB";
 bool InsideFolder(Entry e){
  if(section=="IPTV / Streams"&&e.Kind=="IPTV / Streams"){
   if(sourceScope.Length>0)return EnabledSources().Any(s=>s.Location==sourceScope&&s.Entries.Any(x=>x.Location==e.Location));
   if(folderFilter.Length>0)return EnabledSources().Any(s=>Library.IsWithinFolder(new Uri(s.Location),folderFilter)&&s.Entries.Any(x=>x.Location==e.Location));
  }
  return folderFilter.Length==0||Library.IsWithinFolder(e.Uri,folderFilter);
 }
 void FilterMedia(string filter){mediaFilter=filter;chosenIds.Clear();mediaLimit=2000;Render();}
 Action? streamToolsUpdate;
 string sourceScope="";
 static string StreamGroup(Entry e)=>e.Group.Trim();
 bool ChildEnabled(Dictionary<string,HashSet<string>> masks,string source,string key)=>!masks.TryGetValue(source,out var set)||!set.Contains(key);
 void SetChild(Dictionary<string,HashSet<string>> masks,string source,string key,bool enabled){
  if(!masks.TryGetValue(source,out var set))masks[source]=set=new();
  if(enabled)set.Remove(key);else set.Add(key);ApplyStreamVisibility();
 }
 void ApplyStreamVisibility(){
  if(current?.Kind=="IPTV / Streams"&&!SourceAccepted(current))Stop();
  playedBack.RemoveAll(e=>e.Kind=="IPTV / Streams"&&!SourceAccepted(e));playedForward.RemoveAll(e=>e.Kind=="IPTV / Streams"&&!SourceAccepted(e));prefs.Save();Render();
 }
 IEnumerable<StreamSource> EnabledSources()=>prefs.StreamSources.Where(s=>!prefs.DisabledStreamSources.Contains(s.Location)&&MediaVisible(Entry.From(new Uri(s.Location)))).Select(s=>s with{Entries=s.Entries.Where(e=>ChildEnabled(prefs.DisabledStreamGroups,s.Location,StreamGroup(e))&&ChildEnabled(prefs.DisabledStreamChannels,s.Location,e.Location)).ToList()});
 void ChooseLibraryFolder(){
  var win=new Window{Title=I18n.T("Folders"),Owner=this,Width=480,Height=450,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(12)};win.Content=dock;var buttons=new WrapPanel();DockPanel.SetDock(buttons,Dock.Bottom);dock.Children.Add(buttons);
  var tree=new TreeView();dock.Children.Add(tree);bool iptv=section=="IPTV / Streams";
  var roots=(prefs.Folders??new List<string>()).Where(VisibleFolder).ToList();
  if(iptv)foreach(var s in prefs.StreamSources){var u=new Uri(s.Location);if(u.IsFile&&MediaVisible(Entry.From(u))&&!roots.Any(r=>Library.IsWithinFolder(u,r))&&Path.GetDirectoryName(u.LocalPath) is string dir&&!roots.Contains(dir,StringComparer.OrdinalIgnoreCase))roots.Add(dir);}
  bool VisibleFolder(string path)=>FolderVisible(path)&&!prefs.HiddenFolders.Any(r=>Library.IsWithinFolder(new Uri(Path.Combine(path,".omp-folder-probe")),r));
  TreeViewItem Node(string path){
   var node=new TreeViewItem{Header=Path.GetFileName(Path.TrimEndingDirectorySeparator(path)) is string name&&name.Length>0?name:path,Tag=path,ToolTip=path};node.Items.Add(new TreeViewItem{Header="…"});bool loaded=false;
   node.Expanded+=(_,e)=>{if(e.OriginalSource!=node||loaded)return;loaded=true;node.Items.Clear();try{var opts=new EnumerationOptions{IgnoreInaccessible=true,AttributesToSkip=FileAttributes.Hidden|FileAttributes.System|FileAttributes.ReparsePoint};foreach(var child in Directory.EnumerateDirectories(path,"*",opts).Where(VisibleFolder).OrderBy(x=>x,StringComparer.CurrentCultureIgnoreCase))node.Items.Add(Node(child));}catch{}
    if(iptv)foreach(var file in library.Where(x=>x.Uri.IsFile&&x.Kind=="Playlists"&&MediaVisible(x)&&string.Equals(Path.GetDirectoryName(x.Uri.LocalPath),path,StringComparison.OrdinalIgnoreCase)).Concat(prefs.StreamSources.Select(s=>Entry.From(new Uri(s.Location))).Where(x=>x.Uri.IsFile&&MediaVisible(x)&&string.Equals(Path.GetDirectoryName(x.Uri.LocalPath),path,StringComparison.OrdinalIgnoreCase))).DistinctBy(x=>x.Location))node.Items.Add(new TreeViewItem{Header=file.Name,Tag=file});
   };return node;
  }
  foreach(var root in roots.Distinct(StringComparer.OrdinalIgnoreCase))tree.Items.Add(Node(root));
  if(iptv)foreach(var source in EnabledSources().Where(s=>!new Uri(s.Location).IsFile))tree.Items.Add(new TreeViewItem{Header=source.Name,Tag=Entry.From(new Uri(source.Location))});
  void Apply(string path,string source){folderFilter=path;sourceScope=source;chosenIds.Clear();mediaLimit=2000;Render();win.Close();}
  buttons.Children.Add(B("All folders",()=>Apply("","")));
  buttons.Children.Add(B("Select this folder",async ()=>{if(tree.SelectedItem is not TreeViewItem node)return;if(node.Tag is string path){Apply(path,"");return;}if(iptv&&node.Tag is Entry file){if(!prefs.StreamSources.Any(s=>s.Location==file.Location))await ImportStream(file.Uri);if(EnabledSources().Any(s=>s.Location==file.Location))Apply("",file.Location);}}));
  win.ShowDialog();
 }
 void ManageCollections(){
  var win=new Window{Title=I18n.T("Playlists"),Owner=this,Width=720,Height=510,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(12)};win.Content=dock;var top=new WrapPanel();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
  var layout=new Grid();layout.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(210)});layout.ColumnDefinitions.Add(new ColumnDefinition());dock.Children.Add(layout);
  var lists=new ListBox{DisplayMemberPath="Name"};layout.Children.Add(lists);var files=new ListBox{SelectionMode=SelectionMode.Extended,DisplayMemberPath="Name"};Grid.SetColumn(files,1);layout.Children.Add(files);
  SavedCollection? Selected()=>lists.SelectedItem as SavedCollection;
  void FillFiles(){files.ItemsSource=null;files.ItemsSource=Selected()?.Entries;}
  void Fill(SavedCollection? selected=null){lists.ItemsSource=null;lists.ItemsSource=prefs.Collections;lists.SelectedItem=selected??prefs.Collections.FirstOrDefault();FillFiles();}
  lists.SelectionChanged+=(_,_)=>FillFiles();
  EnableEntryReorder(files,(from,to,after)=>{if(Selected() is SavedCollection collection&&OrderPolicy.Move(collection.Entries,from,to,after)){prefs.Save();FillFiles();}});
  top.Children.Add(B("New collection",()=>{var name=new TextBox{Width=280};if(!Dialog("New collection",name)||string.IsNullOrWhiteSpace(name.Text))return;var collection=new SavedCollection{Name=name.Text.Trim()};prefs.Collections.Add(collection);prefs.Save();Fill(collection);}));
  top.Children.Add(B("Rename",()=>{if(Selected() is not SavedCollection collection)return;var name=new TextBox{Width=280,Text=collection.Name};if(!Dialog("Rename",name)||string.IsNullOrWhiteSpace(name.Text))return;collection.Name=name.Text.Trim();prefs.Save();Fill(collection);}));
  top.Children.Add(B("Add files",()=>{if(Selected() is not SavedCollection collection)return;ChooseCollectionFiles(collection,win);FillFiles();}));
  top.Children.Add(B("Remove selected",()=>{if(Selected() is not SavedCollection collection)return;var ids=files.SelectedItems.OfType<Entry>().Select(e=>e.Location).ToHashSet();collection.Entries.RemoveAll(e=>ids.Contains(e.Location));prefs.Save();FillFiles();}));
  top.Children.Add(B("Delete saved playlist",()=>{if(Selected() is not SavedCollection collection)return;if(PopupTheme.Show(win,I18n.T("Delete saved playlist"),I18n.T("Playlists"),MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return;prefs.Collections.Remove(collection);prefs.Save();Fill();}));
  void PlayCollection(Entry? start){if(Selected() is not SavedCollection collection)return;var available=collection.Entries.Where(e=>e.Uri.IsFile&&File.Exists(e.Uri.LocalPath)&&MediaVisible(e)).ToList();var first=start!=null?available.FirstOrDefault(e=>e.Location==start.Location):available.FirstOrDefault();if(first==null)return;win.Close();SetPlaybackList(available,first,true);Enqueue(available);Play(first);}
  top.Children.Add(B("Play",()=>PlayCollection(null)));files.MouseDoubleClick+=(_,_)=>{if(files.SelectedItem is Entry item)PlayCollection(item);};Fill();win.ShowDialog();
 }
 void ChooseCollectionFiles(SavedCollection collection,Window owner){
  var win=new Window{Title=I18n.T("Add files from library"),Owner=owner,Width=650,Height=520,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(12)};win.Content=dock;
  var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);var searchBox=new TextBox{Margin=new Thickness(4),ToolTip=I18n.T("Search library files")};top.Children.Add(searchBox);
  var row=new WrapPanel();top.Children.Add(row);var kind=new ComboBox{Width=130,ItemsSource=new[]{"All media","Music","Videos","Photos"}.Select(k=>new KeyValuePair<string,string>(k,I18n.T(k))),SelectedValuePath="Key",DisplayMemberPath="Value",SelectedIndex=0};row.Children.Add(kind);
  var favorites=new CheckBox{Content=I18n.T("Favorites"),Margin=new Thickness(8),Foreground=ink};row.Children.Add(favorites);
  var selected=new HashSet<string>(StringComparer.OrdinalIgnoreCase);var available=library.Concat(queue).Where(e=>e.Uri.IsFile&&(e.Kind is "Music" or "Videos" or "Photos")&&MediaVisible(e)).DistinctBy(e=>e.Location,StringComparer.OrdinalIgnoreCase).Where(e=>!collection.Entries.Any(x=>x.Location.Equals(e.Location,StringComparison.OrdinalIgnoreCase))).OrderBy(e=>e.Name,StringComparer.CurrentCultureIgnoreCase).ToList();
  var list=new ListBox();dock.Children.Add(list);var footer=new WrapPanel();DockPanel.SetDock(footer,Dock.Bottom);dock.Children.Insert(dock.Children.Count-1,footer);
  IEnumerable<Entry> Visible()=>available.Where(e=>((string?)kind.SelectedValue=="All media"||e.Kind==(string?)kind.SelectedValue)&&(!favorites.IsChecked.GetValueOrDefault()||prefs.Favorites.Contains(e.Location))).Select(e=>(entry:e,rank:Library.MatchRank(e.Name+" "+(e.Kind=="Music"?SongTitle(e)+" "+SongArtist(e):""),searchBox.Text))).Where(row=>row.rank.HasValue).OrderBy(row=>row.rank).Select(row=>row.entry);
  void Fill(){list.Items.Clear();foreach(var e in Visible()){var check=new CheckBox{Content=e.Name+" · "+I18n.T(e.Kind),IsChecked=selected.Contains(e.Location),Tag=e,Margin=new Thickness(4)};check.Checked+=(_,_)=>selected.Add(e.Location);check.Unchecked+=(_,_)=>selected.Remove(e.Location);list.Items.Add(check);}}
  searchBox.TextChanged+=(_,_)=>Fill();kind.SelectionChanged+=(_,_)=>Fill();favorites.Checked+=(_,_)=>Fill();favorites.Unchecked+=(_,_)=>Fill();
  row.Children.Add(B("Select all visible files",()=>{foreach(var item in Visible())selected.Add(item.Location);Fill();}));row.Children.Add(B("Clear selection",()=>{selected.Clear();Fill();}));
  footer.Children.Add(B("Add selected files",()=>{collection.Entries.AddRange(Library.CollectionFiles(available,available.Where(e=>selected.Contains(e.Location)).Select(e=>e.Location),collection.Entries));prefs.Save();win.Close();}));
  footer.Children.Add(B("Import files",()=>{var dialog=new OpenFileDialog{Multiselect=true,Filter=I18n.T("All media")+"|*.*"};if(dialog.ShowDialog(win)!=true)return;var imported=dialog.FileNames.Select(p=>Entry.From(new Uri(Path.GetFullPath(p)))).ToList();collection.Entries.AddRange(Library.CollectionFiles(imported,imported.Select(e=>e.Location),collection.Entries));prefs.Save();win.Close();}));Fill();win.ShowDialog();
 }
 static readonly Lazy<ControlTemplate> LibraryRowContainerTemplate=new(()=>(ControlTemplate)System.Windows.Markup.XamlReader.Parse("""
  <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="ListBoxItem">
   <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Stretch"/>
  </ControlTemplate>
  """));
 void ConfigureLibraryEntries(){
  entries.Background=Brushes.Transparent;entries.BorderThickness=new Thickness(0);entries.Padding=new Thickness(0,4,0,8);
  entries.HorizontalContentAlignment=HorizontalAlignment.Stretch;entries.SelectionMode=SelectionMode.Single;
  entries.Focusable=false;
  ThinScroll(entries);
  VirtualizingPanel.SetIsVirtualizing(entries,true);
  VirtualizingPanel.SetVirtualizationMode(entries,VirtualizationMode.Recycling);
  VirtualizingPanel.SetScrollUnit(entries,ScrollUnit.Pixel);
  VirtualizingPanel.SetCacheLengthUnit(entries,VirtualizationCacheLengthUnit.Page);
  VirtualizingPanel.SetCacheLength(entries,new VirtualizationCacheLength(1,1));
  ScrollViewer.SetCanContentScroll(entries,true);
  ScrollViewer.SetHorizontalScrollBarVisibility(entries,ScrollBarVisibility.Disabled);
  entries.ItemsPanel=new ItemsPanelTemplate(new FrameworkElementFactory(typeof(VirtualizingStackPanel)));
  entries.ItemTemplate=new DataTemplate(typeof(LibraryRowData)){VisualTree=new FrameworkElementFactory(typeof(LibraryRowHost))};
  var rowStyle=new Style(typeof(ListBoxItem));
  rowStyle.Setters.Add(new Setter(Control.TemplateProperty,LibraryRowContainerTemplate.Value));
  rowStyle.Setters.Add(new Setter(FrameworkElement.FocusVisualStyleProperty,null));
  rowStyle.Setters.Add(new Setter(Control.FocusableProperty,false));
  rowStyle.Setters.Add(new Setter(Control.HorizontalContentAlignmentProperty,HorizontalAlignment.Stretch));
  entries.ItemContainerStyle=rowStyle;
  ConfigureLibraryDensityGestures();
  librarySmoothScroll=SmoothScrollBehavior.Attach(entries,()=>EffectsEnabled,()=>{lastLibraryScroll=Stopwatch.GetTimestamp();});
  entries.AddHandler(ScrollViewer.ScrollChangedEvent,new ScrollChangedEventHandler((_,_)=>{lastLibraryScroll=Stopwatch.GetTimestamp();}));
  entries.SizeChanged+=(_,_)=>{if(browserOpen&&gridMedia)QueueRelayoutLibraryGrid();};
 }
 Border ToolbarDivider()=>new(){Width=1,Height=20,Background=outline,Margin=new Thickness(4,0,4,0),VerticalAlignment=VerticalAlignment.Center,IsHitTestVisible=false};
 void RefreshFilterPills(){
  foreach(var pair in filterButtons){
   bool active=pair.Key==mediaFilter;
   var fg=active?accentInk:ink;
   pair.Value.Button.Background=active?accent:softAccent;
   pair.Value.Button.Foreground=fg;
   pair.Value.Button.Content=IconLabel(pair.Value.GlyphName,pair.Value.Label,fg);
  }
 }
 void BuildMediaBrowser(){
  mediaBrowser.Background=Brushes.Transparent;mediaBrowser.CornerRadius=new CornerRadius(0);mediaBrowser.Margin=new Thickness(0);mediaBrowser.Padding=new Thickness(14,6,14,8);mediaBrowser.Height=double.NaN;
  var dock=new DockPanel();mediaBrowser.Child=dock;
  var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
  var toolbar=new DockPanel{LastChildFill=true,Margin=new Thickness(0,0,0,4)};top.Children.Add(toolbar);
  var utilities=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};DockPanel.SetDock(utilities,Dock.Right);toolbar.Children.Add(utilities);
  var refresh=IconButton("refresh","Rescan",()=>{if(scan?.IsCancellationRequested!=false)_=Scan();});utilities.Children.Add(refresh);
  var sort=IconButton("sort","Sort by",()=>{});var sortMenu=new ContextMenu{Background=panel,Foreground=ink};
  foreach(var key in new[]{"Name","Date modified","Size"})foreach(bool descending in new[]{false,true}){
   var criterion=key;var reverse=descending;var header=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};header.Children.Add(new TextBlock{Text=I18n.T(key)+" · "+(key=="Name"?(reverse?"Z–A":"A–Z"):""),VerticalAlignment=VerticalAlignment.Center});if(key!="Name"){var arrow=Glyph(reverse?"arrowDown":"arrowUp",ink,13,1.8);arrow.Margin=new Thickness(2,0,0,0);header.Children.Add(arrow);}var item=new MenuItem{Header=header,IsCheckable=true};item.Click+=(_,_)=>{sortMedia=criterion;sortDescending=reverse;prefs.LibrarySort=criterion;prefs.LibrarySortDescending=reverse;prefs.Save();chosenIds.Clear();Render();};sortMenu.Items.Add(item);
  }
  var recommended=new MenuItem{Header=I18n.T("Recommended for you"),IsCheckable=true};
  recommended.Click+=(_,_)=>{sortMedia="Recommended for you";sortDescending=false;prefs.LibrarySort=sortMedia;prefs.LibrarySortDescending=false;prefs.Save();chosenIds.Clear();Render();};
  sortMenu.Items.Add(recommended);
  var resetHabits=new MenuItem{Header=I18n.T("Reset recommendation history")};resetHabits.Click+=(_,_)=>{prefs.LocalHabits.Clear();prefs.Save();Render();};sortMenu.Items.Add(resetHabits);
  sort.Click+=(_,_)=>{for(int n=0;n<6;n++)if(sortMenu.Items[n] is MenuItem item)item.IsChecked=new[]{"Name","Date modified","Size"}[n/2]==sortMedia&&(n%2==1)==sortDescending;recommended.IsChecked=sortMedia=="Recommended for you";sortMenu.PlacementTarget=sort;sortMenu.IsOpen=true;};utilities.Children.Add(sort);
  var densityMenu=new ContextMenu();foreach(var size in new[]{("Small",110.0),("Medium",158.0),("Large",230.0)}){var row=new MenuItem{Header=I18n.T(size.Item1),IsCheckable=true};row.Click+=(_,_)=>{prefs.LibraryCardDensity=size.Item2;gridMedia=true;prefs.GridMedia=true;prefs.Save();streamToolsUpdate?.Invoke();RelayoutLibraryGrid(true);};densityMenu.Items.Add(row);}densityMenu.Opened+=(_,_)=>{foreach(MenuItem row in densityMenu.Items)row.IsChecked=false;int ix=prefs.LibraryCardDensity<135?0:prefs.LibraryCardDensity>195?2:1;((MenuItem)densityMenu.Items[ix]).IsChecked=true;};
  var density=IconButton("density","Gesture densityMenu",()=>{});
  density.Click+=(_,_)=>{densityMenu.PlacementTarget=density;densityMenu.IsOpen=true;};
  utilities.Children.Add(density);
  utilities.Children.Add(ToolbarDivider());
  var grid=IconButton("grid","Grid view",()=>{if(gridMedia)return;gridMedia=true;prefs.GridMedia=true;prefs.Save();streamToolsUpdate?.Invoke();RelayoutLibraryGrid(true);});grid.ContextMenu=densityMenu;
  var list=IconButton("list","List view",()=>{if(!gridMedia)return;gridMedia=false;prefs.GridMedia=false;prefs.Save();streamToolsUpdate?.Invoke();RelayoutLibraryGrid(true);});
  utilities.Children.Add(grid);utilities.Children.Add(list);
  var filtersScroll=new ScrollViewer{HorizontalScrollBarVisibility=ScrollBarVisibility.Hidden,VerticalScrollBarVisibility=ScrollBarVisibility.Disabled,Content=mediaTools,VerticalAlignment=VerticalAlignment.Center};
  filtersScroll.PreviewMouseWheel+=(_,e)=>{if(filtersScroll.ScrollableWidth<=0)return;filtersScroll.ScrollToHorizontalOffset(Math.Clamp(filtersScroll.HorizontalOffset-e.Delta*0.45,0,filtersScroll.ScrollableWidth));e.Handled=true;};
  filtersScrollBar=filtersScroll;toolbar.Children.Add(filtersScroll);
  var kinds=new[]{("All media","stack"),("Videos","film"),("Music","music"),("Photos","photo")};
  foreach(var (key,glyph) in kinds){var button=B(key,()=>FilterMedia(key));button.Height=32;button.MinHeight=0;button.Padding=new Thickness(8,0,8,0);button.Margin=new Thickness(1.5,0,1.5,0);filterButtons[key]=(button,glyph,key);mediaTools.Children.Add(button);}
  var filterDivider=ToolbarDivider();mediaTools.Children.Add(filterDivider);
  var sourceManager=B("Manage IPTV sources",ManageStreamSources);sourceManager.Visibility=Visibility.Collapsed;mediaTools.Children.Add(sourceManager);
  var importSource=B("Import M3U file",async ()=>{var picker=new OpenFileDialog{Filter="M3U / HLS|*.m3u;*.m3u8",Multiselect=true};if(picker.ShowDialog(this)==true)foreach(var path in picker.FileNames)await ImportStream(new Uri(Path.GetFullPath(path)));});mediaTools.Children.Add(importSource);
  var addSource=B("Add URL",OpenUrl);mediaTools.Children.Add(addSource);
  var folders=B("Folders",()=>{});folders.Content=IconLabel("folder","Folders");
  folders.Click+=(_,_)=>{
   var menu=new ContextMenu{Background=panel,Foreground=ink};
   var allItem=new MenuItem{Header=I18n.T("All folders"),IsCheckable=true,IsChecked=folderFilter.Length==0&&sourceScope.Length==0};
   allItem.Click+=(_,_)=>{folderFilter="";sourceScope="";chosenIds.Clear();mediaLimit=2000;Render();};
   menu.Items.Add(allItem);
   var roots=(prefs.Folders??new List<string>()).Where(FolderVisible).Distinct(StringComparer.OrdinalIgnoreCase).ToList();
   if(roots.Count>0)menu.Items.Add(new Separator());
   foreach(var root in roots){
    var dir=root;var name=Path.GetFileName(Path.TrimEndingDirectorySeparator(dir));if(string.IsNullOrEmpty(name))name=dir;
    var mi=new MenuItem{Header=name,ToolTip=dir,IsCheckable=true,IsChecked=string.Equals(folderFilter,dir,StringComparison.OrdinalIgnoreCase)&&sourceScope.Length==0};
    mi.Click+=(_,_)=>{folderFilter=dir;sourceScope="";chosenIds.Clear();mediaLimit=2000;Render();};
    menu.Items.Add(mi);
   }
   menu.Items.Add(new Separator());
   var browse=new MenuItem{Header=L("Browse folder tree…","Duyệt cây thư mục…")};
   browse.Click+=(_,_)=>ChooseLibraryFolder();
   menu.Items.Add(browse);
   menu.PlacementTarget=folders;menu.IsOpen=true;
  };
  mediaTools.Children.Add(folders);
  var collections=B("Collections",ManageCollections);mediaTools.Children.Add(collections);
  var folderManager=B("Manage folders",ManageFolders);folderManager.Content=IconLabel("folder","Manage folders");mediaTools.Children.Add(folderManager);
  foreach(var b in new[]{sourceManager,importSource,addSource,folders,collections,folderManager}){b.Height=32;b.MinHeight=0;b.Margin=new Thickness(1.5,0,1.5,0);b.Padding=new Thickness(8,0,8,0);b.Background=softAccent;}
  streamToolsUpdate=()=>{bool streams=section=="IPTV / Streams";sourceManager.Visibility=streams?Visibility.Visible:Visibility.Collapsed;importSource.Visibility=streams?Visibility.Visible:Visibility.Collapsed;addSource.Visibility=streams?Visibility.Visible:Visibility.Collapsed;folders.Visibility=Visibility.Visible;folderManager.Visibility=streams?Visibility.Collapsed:Visibility.Visible;collections.Visibility=section=="Playlists"?Visibility.Visible:Visibility.Collapsed;filterDivider.Visibility=streams?Visibility.Collapsed:Visibility.Visible;foreach(var pair in filterButtons.Values)pair.Button.Visibility=streams?Visibility.Collapsed:Visibility.Visible;grid.Content=Glyph("grid",gridMedia?accent:mutedInk);list.Content=Glyph("list",gridMedia?mutedInk:accent);};
  RefreshFilterPills();
  folderCaption.Foreground=mutedInk;folderCaption.FontSize=11.5;folderCaption.TextTrimming=TextTrimming.CharacterEllipsis;folderCaption.Margin=new Thickness(4,2,4,4);top.Children.Add(folderCaption);
  loadMore.Content=I18n.T("Load more");loadMore.Background=softAccent;loadMore.Foreground=ink;loadMore.Margin=new Thickness(0,6,0,2);loadMore.Padding=new Thickness(12,7,12,7);StyleButton(loadMore);loadMore.Click+=(_,_)=>{mediaLimit+=2000;Render();};DockPanel.SetDock(loadMore,Dock.Bottom);dock.Children.Add(loadMore);dock.Children.Add(entries);
 }
 void UpdateSelection(){var picked=filteredMedia.Where(e=>chosenIds.Contains(e.Location)).ToArray();selectionCount.Text=I18n.T("{0} selected",picked.Length.ToString())+" ("+SizeLabel(picked.Sum(e=>Facts(e).size))+")";clearSelected.IsEnabled=picked.Length>0;}
 async Task OpenChosen(Entry? single=null){var list=single!=null?new List<Entry>{single}:filteredMedia.Where(e=>chosenIds.Contains(e.Location)).ToList();if(list.Count==0)return;var first=list[0];prefs.LastLibraryAnchor=first.Location;var context=list.Count>1?list:filteredMedia.ToList();if(list.Count==1&&!string.IsNullOrWhiteSpace(search.Text)){var all=library.Concat(queue).Concat(EnabledSources().SelectMany(s=>s.Entries)).Where(e=>MediaVisible(e)&&(e.Kind!="IPTV / Streams"||SourceAccepted(e))).OrderBy(SongTitle,StringComparer.CurrentCultureIgnoreCase);context=Library.SearchPlayback(all,first);}search.Clear();chosenIds.Clear();if(first.Kind=="Playlists"&&first.Uri.IsFile){await AddFiles(new[]{first.Uri.LocalPath});return;}SetPlaybackList(context,first);Enqueue(list);Play(first);}
 readonly HashSet<ILibraryTileBinding> activeLibraryTiles=new();
 internal void RegisterTile(ILibraryTileBinding tile)=>activeLibraryTiles.Add(tile);
 internal void UnregisterTile(ILibraryTileBinding tile)=>activeLibraryTiles.Remove(tile);
 internal void RefreshLibraryTileVisuals(){foreach(var tile in activeLibraryTiles)tile.RefreshSelection();}
 internal string TileTitle(Entry item)=>item.Kind=="Music"?SongTitle(item):item.Name;
 internal string TileDetail(Entry item)=>(item.Uri.IsFile?Path.GetExtension(item.Uri.LocalPath).TrimStart('.').ToUpperInvariant():item.Kind)+" • "+SizeLabel(Facts(item).size);
 internal bool IsTileSelected(Entry item)=>chosenIds.Contains(item.Location)||selectedMediaLocation==item.Location;
 internal bool IsTileFavorite(Entry item)=>prefs.Favorites.Contains(item.Location);
 internal Task WaitLibraryScrollIdle(CancellationToken token)=>WaitLibraryIdle(token);
 internal void ToggleFavoriteFromTile(Entry item,ILibraryTileBinding tile){if(!prefs.Favorites.Add(item.Location))prefs.Favorites.Remove(item.Location);prefs.Save();if(section=="Favorites")Render();else tile.RefreshSelection();}
 internal void ToggleTileSelection(Entry item){if(!chosenIds.Add(item.Location))chosenIds.Remove(item.Location);selectedMediaLocation=item.Location;UpdateSelection();RefreshLibraryTileVisuals();}
 internal Task OpenFromTile(Entry item){selectedMediaLocation=item.Location;return OpenChosen(item);}
 internal ContextMenu BuildTileContextMenu(Entry item)=>SongMenu(item);
 void UpdateVisibleSong(Entry e,BitmapSource? art=null){if(art!=null){MediaThumbnail.Remember(e.Location,art);if(showingTrackList)RenderTrackList();}var title=SongTitle(e);foreach(var tile in activeLibraryTiles)if(tile.BoundLocation==e.Location)tile.RefreshSongMetadata(title,art);}
 void NoteHabit(Entry item){
  if(Environment.GetEnvironmentVariable("CI")=="true"||!item.Uri.IsFile)return;
  double now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();
  var row=prefs.LocalHabits.GetValueOrDefault(item.Location)??new MediaHabit();
  if(now-row.Last<30)return;
  double decay=Math.Exp(-Math.Max(0,now-row.Last)/(30*86400));
  row.Count=Math.Min(100,row.Count*decay+1);
  foreach(var key in row.Hours.Keys.ToArray())row.Hours[key]*=decay;
  int slot=DateTime.Now.Hour/6;row.Hours[slot]=row.Hours.GetValueOrDefault(slot)+1;
  row.Last=now;prefs.LocalHabits[item.Location]=row;
  if(prefs.LocalHabits.Count>2000)prefs.LocalHabits=prefs.LocalHabits.OrderByDescending(x=>x.Value.Last).Take(2000).ToDictionary(x=>x.Key,x=>x.Value);
 }
 Dictionary<string,double> RecommendationScores(List<Entry> candidates){
  double now=DateTimeOffset.UtcNow.ToUnixTimeSeconds();int slot=DateTime.Now.Hour/6;
  var known=library.Concat(queue).Concat(prefs.History).Concat(history).Concat(candidates).DistinctBy(x=>x.Location).ToList();
  var folder=new Dictionary<string,double>();var artist=new Dictionary<string,double>();var kind=new Dictionary<string,double>();var personal=new Dictionary<string,double>();
  var recent=prefs.History.Select((x,i)=>(x.Location,Weight:1.0/(i+1))).DistinctBy(x=>x.Location).ToDictionary(x=>x.Location,x=>x.Weight);
  (string f,string a,string k) Features(Entry x)=>(x.Uri.IsFile?Path.GetDirectoryName(x.Uri.LocalPath)??"":"",x.Kind=="Music"?SongArtist(x).Trim().ToLowerInvariant():"",x.Kind);
  void Add(Dictionary<string,double> map,string key,double value){if(key.Length>0)map[key]=map.GetValueOrDefault(key)+value;}
  foreach(var item in known){
   var row=prefs.LocalHabits.GetValueOrDefault(item.Location);
   double decay=row==null?0:Math.Exp(-Math.Max(0,now-row.Last)/(30*86400));
   double evidence=(row==null?recent.GetValueOrDefault(item.Location):row.Count*decay)+(prefs.Favorites.Contains(item.Location)?4:0);
   personal[item.Location]=evidence+(row==null?0:.5*row.Hours.GetValueOrDefault(slot)*decay);
   var (f,a,k)=Features(item);Add(folder,f,evidence);Add(artist,a,evidence);Add(kind,k,evidence);
  }
  double total=personal.Values.Sum()+Math.Max(1,known.Count),ft=folder.Values.Sum()+Math.Max(1,folder.Count),at=artist.Values.Sum()+Math.Max(1,artist.Count),kt=kind.Values.Sum()+Math.Max(1,kind.Count);
  return candidates.ToDictionary(x=>x.Location,x=>{var (f,a,k)=Features(x);return .65*(1+personal.GetValueOrDefault(x.Location))/total+.15*(1+folder.GetValueOrDefault(f))/ft+.15*(1+artist.GetValueOrDefault(a))/at+.05*(1+kind.GetValueOrDefault(k))/kt;});
 }
 long libraryRenderRevision;
 List<LibraryRowData> libraryRows=new();
 int lastRenderedColumns=1;
 double lastRenderedCardWidth;
 bool? lastRenderedGridMode;
 bool libraryRelayoutQueued;
 (int columns,double cardWidth,double thumbHeight,double gap) ComputeLibraryLayout(){
  const double gap=10;
  double available=entries.ActualWidth>40?entries.ActualWidth-22:Math.Max(220,ActualWidth-sideCol.Width.Value-56);
  if(!gridMedia)return (1,Math.Max(200,available),46,4);
  double target=Math.Clamp(prefs.LibraryCardDensity,110,250);
  int columns=Math.Max(1,(int)((available+gap)/(target+gap)));
  double cardWidth=Math.Max(108,Math.Floor((available-gap*(columns-1))/columns));
  double thumbHeight=Math.Max(80,Math.Round((cardWidth-14)*0.75));
  return (columns,cardWidth,thumbHeight,gap);
 }
 void QueueRelayoutLibraryGrid(){
  if(closing||libraryRelayoutQueued)return;
  libraryRelayoutQueued=true;
  Dispatcher.BeginInvoke(DispatcherPriority.Render,new Action(()=>{libraryRelayoutQueued=false;if(!closing)RelayoutLibraryGrid();}));
 }
 internal void RelayoutLibraryGrid(bool force=false){
  if(!browserOpen){libraryViewDirty=true;return;}
  var (columns,cardWidth,_,_)=ComputeLibraryLayout();
  if(!force&&lastRenderedGridMode==gridMedia&&columns==lastRenderedColumns&&Math.Abs(cardWidth-lastRenderedCardWidth)<=2)return;
  PopulateLibraryRows();
 }
 void PopulateLibraryRows(){
  var revision=++libraryRenderRevision;
  var (columns,cardWidth,thumbHeight,gap)=ComputeLibraryLayout();
  int countShown=Math.Min(filteredMedia.Count,mediaLimit);
  var rows=new List<LibraryRowData>((countShown+columns-1)/Math.Max(1,columns));
  if(!gridMedia){
   for(int i=0;i<countShown;i++)rows.Add(new LibraryRowData(new[]{filteredMedia[i]},false,cardWidth,thumbHeight,gap,revision));
  }else{
   for(int i=0;i<countShown;i+=columns){
    int take=Math.Min(columns,countShown-i);
    var slice=new Entry[take];
    for(int j=0;j<take;j++)slice[j]=filteredMedia[i+j];
    rows.Add(new LibraryRowData(slice,true,cardWidth,thumbHeight,gap,revision));
   }
  }
  libraryRows=rows;
  lastRenderedColumns=columns;
  lastRenderedCardWidth=cardWidth;
  lastRenderedGridMode=gridMedia;
  libraryViewDirty=false;
  entries.ItemsSource=libraryRows;
  RestoreLibraryAnchor();
 }
 void ScrollEntryIntoView(string location){
  if(libraryRows.Count==0)return;
  int index=filteredMedia.FindIndex(e=>e.Location==location);
  if(index<0||index>=mediaLimit)return;
  int rowIndex=gridMedia?index/Math.Max(1,lastRenderedColumns):index;
  if(rowIndex>=0&&rowIndex<libraryRows.Count)entries.ScrollIntoView(libraryRows[rowIndex]);
 }
 void Render(){
  streamToolsUpdate?.Invoke();
  if(showingTrackList)RenderTrackList();
  foreach(var pair in navButtons)pair.Value.Background=pair.Key==section?selectionAccent:Brushes.Transparent;
  RefreshFilterPills();
  IEnumerable<Entry> visible=section switch{"Now playing" when current!=null=>externalFolderEntries.Any(e=>e.Location==current.Location)?externalFolderEntries:queue,"Recently played"=>history,"Favorites"=>library.Concat(queue).Where(x=>prefs.Favorites.Contains(x.Location)),"IPTV / Streams"=>EnabledSources().SelectMany(s=>s.Entries).Concat(library.Where(x=>x.Kind=="IPTV / Streams"&&x.Uri.IsFile&&sourceScope.Length==0&&folderFilter.Length==0&& !prefs.StreamSources.Any(s=>s.Entries.Any(e=>e.Location==x.Location)))),"Playlists"=>library.Concat(queue).Where(x=>x.Kind==section),_=>library.Concat(queue).Concat(EnabledSources().SelectMany(s=>s.Entries)).Where(e=>e.Kind!="IPTV / Streams"||SourceAccepted(e))};
  var ranks=new Dictionary<string,int>();var query=search.Text;
  var filtered=visible.DistinctBy(x=>x.Location).Where(x=>{
   if(!(mediaFilter=="All media"||x.Kind==mediaFilter)||!MediaVisible(x)||!InsideFolder(x))return false;
   if(x.Kind=="IPTV / Streams"&&prefs.StreamSources.Any(s=>s.Entries.Any(e=>e.Location==x.Location))&&!SourceAccepted(x))return false;
   if(query.Length==0)return true;
   var rank=Library.MatchRank(x.Name+" "+(x.Kind=="Music"?SongTitle(x)+" "+SongArtist(x):"")+" "+x.Group+" "+(x.Uri.IsFile?Path.GetDirectoryName(x.Uri.LocalPath):""),query);
   if(rank==null)return false;ranks[x.Location]=rank.Value;return true;
  });
  var candidates=filtered.ToList();
  var recommendations=sortMedia=="Recommended for you"?RecommendationScores(candidates):new Dictionary<string,double>();
  filtered=candidates;
  filteredMedia=(sortMedia=="Recommended for you"?filtered.OrderByDescending(x=>recommendations.GetValueOrDefault(x.Location)).ThenBy(SongTitle,StringComparer.CurrentCultureIgnoreCase):sortMedia=="Size"?(sortDescending?filtered.OrderByDescending(x=>Facts(x).size):filtered.OrderBy(x=>Facts(x).size)):sortMedia=="Date modified"?(sortDescending?filtered.OrderByDescending(x=>Facts(x).date):filtered.OrderBy(x=>Facts(x).date)):sortDescending?filtered.OrderByDescending(SongTitle,StringComparer.CurrentCultureIgnoreCase):filtered.OrderBy(SongTitle,StringComparer.CurrentCultureIgnoreCase)).ThenBy(x=>x.Location,StringComparer.Ordinal).ToList();
  if(query.Length>0)filteredMedia=filteredMedia.OrderBy(x=>ranks.GetValueOrDefault(x.Location)).ToList();
  chosenIds.IntersectWith(filteredMedia.Select(x=>x.Location));folderCaption.Text=sourceScope.Length>0?EnabledSources().FirstOrDefault(s=>s.Location==sourceScope)?.Name??sourceScope:folderFilter;folderCaption.Visibility=folderCaption.Text.Length==0?Visibility.Collapsed:Visibility.Visible;
  loadMore.Visibility=filteredMedia.Count>mediaLimit?Visibility.Visible:Visibility.Collapsed;count.Text=I18n.T("{0} items · {1} scanned",filteredMedia.Count,library.Count);UpdateSelection();
  if(!browserOpen){libraryViewDirty=true;return;}
  PopulateLibraryRows();
  DebugEvent("library render section="+section+" rows="+libraryRows.Count+" total="+filteredMedia.Count);
 }
 string RepeatLabel()=>prefs.RepeatMode==RepeatMode.One?"Repeat one":prefs.RepeatMode==RepeatMode.All?"Repeat all":"Repeat off";
 Button MakeShuffleButton(){var button=IconButton("shuffle","Shuffle",()=>{shuffle=!shuffle;prefs.Shuffle=shuffle;prefs.Save();RefreshShuffleButtons();status.Text=I18n.T(shuffle?"Shuffle on":"Shuffle off");});shuffleButtons.Add(button);RefreshShuffleButtons();return button;}
 Button MakeRepeatButton(){var button=IconButton("repeat",RepeatLabel(),()=>{prefs.RepeatMode=(RepeatMode)(((int)prefs.RepeatMode+1)%3);prefs.Save();RefreshRepeatButtons();});repeatButtons.Add(button);RefreshRepeatButtons();return button;}
 void SetModeAppearance(Button button,string glyph,string label,bool active,bool single=false){
  var box=new Grid{Width=34,Height=34,IsHitTestVisible=false};
  box.Children.Add(Glyph(glyph,active?accent:mutedInk,18,active?1.98:1.65));
  if(single){box.Children.Add(new TextBlock{Text="1",FontSize=8,FontWeight=FontWeights.Medium,Foreground=accent,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,IsHitTestVisible=false});}
  button.Content=box;button.Background=Brushes.Transparent;button.Opacity=1;button.ToolTip=I18n.T(label);System.Windows.Automation.AutomationProperties.SetName(button,I18n.T(label));
 }
 void RefreshShuffleButtons(){foreach(var button in shuffleButtons)SetModeAppearance(button,"shuffle",shuffle?"Shuffle on":"Shuffle off",shuffle);}
 void RefreshRepeatButtons(){foreach(var button in repeatButtons)SetModeAppearance(button,"repeat",RepeatLabel(),prefs.RepeatMode!=RepeatMode.Off,prefs.RepeatMode==RepeatMode.One);}
 void HandlePlaybackEnd(){if(closing||endHandled||current==null||current.Kind=="Photos")return;endHandled=true;CancelTrackTransition();CancelSeekFade();prefs.Resume.Remove(current.Location);prefs.Save();pendingResume=null;if(prefs.RepeatMode==RepeatMode.One){Play(current);pendingResume=null;return;}NextCore(true);}
 void Enqueue(IEnumerable<Entry> items){foreach(var e in items)if(e.Kind!="Playlists"&&(e.Kind!="IPTV / Streams"||SourceAccepted(e))&&!queue.Any(x=>x.Location==e.Location))queue.Add(e);Render();}
 bool importingStream;
 bool SourceAccepted(Entry item)=>EnabledSources().Any(s=>s.Entries.Any(x=>x.Location==item.Location));
 bool ConsentToSource(){
  var owner=System.Windows.Application.Current.Windows.OfType<Window>().FirstOrDefault(x=>x.IsActive)??this;
  var dialog=new Window{Owner=owner,Title=I18n.T("IPTV / M3U usage terms"),SizeToContent=SizeToContent.WidthAndHeight,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=surface,Foreground=ink};
  var pane=new StackPanel{Width=430,Margin=new Thickness(18)};dialog.Content=pane;
  pane.Children.Add(new TextBlock{Text=I18n.T("Only import streams and playlists you have permission to use. You are responsible for checking copyright and provider terms. This app does not supply channels or bypass access restrictions."),TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,12)});
  var agree=new CheckBox{Content=I18n.T("I agree to the usage terms"),Foreground=ink,Margin=new Thickness(0,0,0,12)};pane.Children.Add(agree);
  var actions=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};pane.Children.Add(actions);
  var cancel=B("Cancel",()=>dialog.DialogResult=false);cancel.IsCancel=true;actions.Children.Add(cancel);
  var accept=B("Accept and import",()=>{if(agree.IsChecked==true)dialog.DialogResult=true;});accept.IsEnabled=false;actions.Children.Add(accept);
  agree.Checked+=(_,_)=>accept.IsEnabled=true;agree.Unchecked+=(_,_)=>accept.IsEnabled=false;
  return dialog.ShowDialog()==true && agree.IsChecked==true;
 }
 void RemoveOrphanedStreams(IEnumerable<string> previous){
  var remaining=prefs.StreamSources.SelectMany(s=>s.Entries).Select(e=>e.Location).ToHashSet();var removed=previous.Where(id=>!remaining.Contains(id)).ToHashSet();
  if(current!=null&&removed.Contains(current.Location))Stop();
  queue.RemoveAll(e=>removed.Contains(e.Location));playbackList.RemoveAll(e=>removed.Contains(e.Location));playedBack.RemoveAll(e=>removed.Contains(e.Location));playedForward.RemoveAll(e=>removed.Contains(e.Location));history.RemoveAll(e=>removed.Contains(e.Location));prefs.History.RemoveAll(e=>removed.Contains(e.Location));
 }
 void StoreSource(Uri uri,List<Entry> entries,bool remoteManifest=false){
  var old=prefs.StreamSources.Where(s=>s.Location==uri.AbsoluteUri).SelectMany(s=>s.Entries).Select(e=>e.Location).ToArray();
  var index=prefs.StreamSources.FindIndex(s=>s.Location==uri.AbsoluteUri);var source=new StreamSource(uri.AbsoluteUri,entries,remoteManifest);if(index<0)prefs.StreamSources.Add(source);else prefs.StreamSources[index]=source;
  RemoveOrphanedStreams(old);var replacements=entries.DistinctBy(e=>e.Location).ToDictionary(e=>e.Location);for(int i=0;i<queue.Count;i++)if(replacements.TryGetValue(queue[i].Location,out var replacement))queue[i]=replacement;prefs.Save();Enqueue(entries);
 }
 async Task ImportStream(Uri u,bool playFirst=false,bool forcePlaylist=false){
  if(importingStream||!ConsentToSource())return;importingStream=true;
  try{
   List<Entry> entries;
   bool manifest=forcePlaylist||new[]{".m3u",".m3u8"}.Contains(Path.GetExtension(u.AbsolutePath),StringComparer.OrdinalIgnoreCase);
   if(forcePlaylist&&!u.IsFile&&u.Scheme!="http"&&u.Scheme!="https"){status.Text=I18n.T("Invalid stream URL");return;}
   if(u.IsFile||manifest&&(u.Scheme=="http"||u.Scheme=="https")){
    string text;Uri origin=u;
    if(u.IsFile){if(new FileInfo(u.LocalPath).Length>25*1024*1024)throw new InvalidDataException("Playlist too large");text=await File.ReadAllTextAsync(u.LocalPath);}
    else{using var client=new System.Net.Http.HttpClient{Timeout=TimeSpan.FromSeconds(30)};using var response=await client.GetAsync(u,System.Net.Http.HttpCompletionOption.ResponseHeadersRead);response.EnsureSuccessStatusCode();origin=response.RequestMessage?.RequestUri??u;if(!Library.Network(origin))throw new InvalidDataException("Invalid stream URL");using var input=await response.Content.ReadAsStreamAsync();using var output=new MemoryStream();var buffer=new byte[16384];int n;while((n=await input.ReadAsync(buffer))>0){if(output.Length+n>25*1024*1024)throw new InvalidDataException("Playlist too large");output.Write(buffer,0,n);}text=Encoding.UTF8.GetString(output.ToArray());}
    entries=Library.Hls(text)?new(){Entry.From(u) with{Kind="IPTV / Streams"}}:Library.Parse(text,origin);
   }else entries=new(){Entry.From(u) with{Kind="IPTV / Streams"}};
   if(entries.Count==0){status.Text=I18n.T("No media found");return;}
   StoreSource(u,entries,!u.IsFile&&manifest);status.Text=I18n.T("Imported {0} streams",entries.Count.ToString());
   if(!playFirst){ChangeSection("IPTV / Streams");search.Clear();Render();}
   if(playFirst){SetPlaybackList(entries,entries[0]);Play(entries[0]);}
  }catch(Exception e){status.Text=e.Message;}finally{importingStream=false;}
 }
 void ManageStreamSources(){
  var dialog=new Window{Title=I18n.T("Manage IPTV sources"),Owner=this,Width=610,Height=440,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(12)};dialog.Content=dock;
  var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);var urlBox=new TextBox{Margin=new Thickness(4)};top.Children.Add(urlBox);
  var buttons=new WrapPanel();top.Children.Add(buttons);
  var info=new TextBlock{TextWrapping=TextWrapping.Wrap,Margin=new Thickness(4)};top.Children.Add(info);
  var rows=new TreeView();dock.Children.Add(rows);
  StreamSource? SelectedSource(){return (rows.SelectedItem as TreeViewItem)?.Tag as StreamSource;}
  void Fill(){
   rows.Items.Clear();
   foreach(var source in prefs.StreamSources){
    var root=new TreeViewItem{Tag=source};
    var check=new CheckBox{Content=source.Name+" · "+source.Entries.Count,IsChecked=!prefs.DisabledStreamSources.Contains(source.Location)};
    root.Header=check;
    var children=new List<TreeViewItem>();
    foreach(var group in source.Entries.GroupBy(StreamGroup)){
     var key=group.Key;var node=new TreeViewItem{Tag=source,IsEnabled=check.IsChecked==true};
     var groupCheck=new CheckBox{Content=(key.Length==0?I18n.T("Ungrouped channels"):key)+" · "+group.Count(),IsChecked=ChildEnabled(prefs.DisabledStreamGroups,source.Location,key)};
     node.Header=groupCheck;node.Items.Add(new TreeViewItem{Header="…"});
     node.Expanded+=(_,_)=>{
      if(node.Items.Count!=1||node.Items[0] is not TreeViewItem placeholder||!Equals(placeholder.Header,"…"))return;
      node.Items.Clear();
      foreach(var entry in group){var channel=new CheckBox{Content=entry.Name,IsChecked=ChildEnabled(prefs.DisabledStreamChannels,source.Location,entry.Location),IsEnabled=groupCheck.IsChecked==true};
       channel.Checked+=(_,_)=>SetChild(prefs.DisabledStreamChannels,source.Location,entry.Location,true);channel.Unchecked+=(_,_)=>SetChild(prefs.DisabledStreamChannels,source.Location,entry.Location,false);
       node.Items.Add(new TreeViewItem{Tag=source,Header=channel});
      }
     };
     void GroupChanged(){SetChild(prefs.DisabledStreamGroups,source.Location,key,groupCheck.IsChecked==true);foreach(var child in node.Items.OfType<TreeViewItem>())if(child.Header is CheckBox ch)ch.IsEnabled=groupCheck.IsChecked==true;}
     groupCheck.Checked+=(_,_)=>GroupChanged();groupCheck.Unchecked+=(_,_)=>GroupChanged();
     children.Add(node);root.Items.Add(node);
    }
    void SourceChanged(){if(check.IsChecked==true)prefs.DisabledStreamSources.Remove(source.Location);else prefs.DisabledStreamSources.Add(source.Location);foreach(var node in children)node.IsEnabled=check.IsChecked==true;if(sourceScope==source.Location&&check.IsChecked!=true)sourceScope="";ApplyStreamVisibility();}
    check.Checked+=(_,_)=>SourceChanged();check.Unchecked+=(_,_)=>SourceChanged();rows.Items.Add(root);
   }
   info.Text=status.Text;
  }
  async Task Run(Uri u,bool forcePlaylist=false){if(importingStream)return;buttons.IsEnabled=false;try{await ImportStream(u,false,forcePlaylist);}finally{buttons.IsEnabled=true;Fill();}}
  buttons.Children.Add(B("Add URL",async ()=>{if(Uri.TryCreate(urlBox.Text.Trim(),UriKind.Absolute,out var uri)&&Library.Network(uri))await Run(uri);else info.Text=I18n.T("Invalid stream URL");}));
  buttons.Children.Add(B("Import playlist URL",async ()=>{if(Uri.TryCreate(urlBox.Text.Trim(),UriKind.Absolute,out var uri)&&Library.Network(uri))await Run(uri,true);else info.Text=I18n.T("Invalid stream URL");}));
  buttons.Children.Add(B("Import M3U file",async ()=>{var pick=new OpenFileDialog{Filter="M3U / HLS|*.m3u;*.m3u8",Multiselect=true};if(pick.ShowDialog(dialog)==true)foreach(var path in pick.FileNames)await Run(new Uri(Path.GetFullPath(path)));}));
  buttons.Children.Add(B("Enable / disable source",()=>{if(SelectedSource() is not StreamSource source)return;if(!prefs.DisabledStreamSources.Add(source.Location))prefs.DisabledStreamSources.Remove(source.Location);if(sourceScope==source.Location)sourceScope="";ApplyStreamVisibility();Fill();}));
  buttons.Children.Add(B("Refresh source",async ()=>{if(SelectedSource() is StreamSource source)await Run(new Uri(source.Location),source.RemoteManifest||source.Entries.Any(e=>e.Location!=source.Location));}));
  buttons.Children.Add(B("Remove source",()=>{if(importingStream||SelectedSource() is not StreamSource source)return;if(PopupTheme.Show(dialog,I18n.T("Remove the saved source and its exclusive channels. Original files are not deleted."),I18n.T("Remove source?"),MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return;prefs.StreamSources.Remove(source);prefs.DisabledStreamSources.Remove(source.Location);prefs.DisabledStreamGroups.Remove(source.Location);prefs.DisabledStreamChannels.Remove(source.Location);if(sourceScope==source.Location)sourceScope="";RemoveOrphanedStreams(source.Entries.Select(e=>e.Location));prefs.Save();Render();Fill();}));
  Fill();dialog.ShowDialog();
 }
 List<Entry> externalFolderEntries=new();
 long externalFolderRevision;
 void ClearExternalFolder(){externalFolderRevision++;externalFolderEntries=new List<Entry>();}
 async Task OpenExternalFiles(string[] paths){
  var selected=Library.ExternalFiles(paths);
  if(selected.Count==0)return;
  ClearExternalFolder();
  if(selected[0].Kind=="Playlists"){await AddFiles(selected.Select(e=>e.Uri.LocalPath).ToArray());return;}
  StopSlideshow();search.Clear();
  selected=selected.Where(e=>e.Kind!="Playlists").ToList();
  var first=selected[0];var revision=externalFolderRevision;
  externalFolderEntries=selected;
  SetPlaybackList(selected,first);Enqueue(selected);Play(first);
  var rows=await Task.Run(()=>Library.ExternalSiblings(selected));
  if(closing||revision!=externalFolderRevision||current is not Entry active||!externalFolderEntries.Any(e=>e.Location==active.Location)||rows.Count==0)return;
  externalFolderEntries=rows;SetPlaybackList(rows,active);Enqueue(rows);
 }
 void OpenFiles(){var p=new OpenFileDialog{Multiselect=true,Filter=I18n.T("All media")+"|*.*"};if(p.ShowDialog()==true)_=AddFiles(p.FileNames);}
 async Task AddFiles(string[] paths){ClearExternalFolder();var result=new List<Entry>();try{foreach(var path in paths){var u=new Uri(Path.GetFullPath(path));if(Entry.KindOf(u)=="Playlists"){await ImportStream(u,true);}else result.Add(Entry.From(u));}if(result.Count>0){Enqueue(result);SetPlaybackList(result,result[0]);if(result.Count==1&&paths.Length==1)explicitPlaybackList=false;Play(result[0]);}}catch(Exception e){status.Text=e.Message;}}
 async Task Select(Entry e){if(e.Kind=="Playlists"&&e.Uri.IsFile){await AddFiles(new[]{e.Uri.LocalPath});return;}SetPlaybackList(filteredMedia,e);Enqueue(new[]{e});Play(e);}
 async void OpenUrl(){var box=new TextBox{MinWidth=420};if(!Dialog("Open URL / M3U",box))return;if(!Uri.TryCreate(box.Text.Trim(),UriKind.Absolute,out var u)||!Library.Network(u)){status.Text=I18n.T("Invalid stream URL");return;}await ImportStream(u,true);}
 // Stop and detach the previous native media before releasing our reference.
 void ReleasePlaybackMedia(){
  player.Stop();
  if(video.MediaPlayer!=null)video.MediaPlayer=null;
  player.Media=null;
  var previous=media;media=null;previous?.Dispose();
 }
 void Play(Entry e){if(externalFolderEntries.Count>0&&!externalFolderEntries.Any(x=>x.Location==e.Location))ClearExternalFolder();CancelTrackTransition();PlayNow(e);}
 readonly Border photoFilmstrip=new(){HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Bottom,Margin=new Thickness(0,0,0,12),Padding=new Thickness(5),CornerRadius=new CornerRadius(7),Background=new SolidColorBrush(Color.FromArgb(150,0,0,0)),IsHitTestVisible=false,Visibility=Visibility.Collapsed,Opacity=0};
 readonly StackPanel photoFilmstripRows=new(){Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
 readonly DispatcherTimer photoFilmstripTimer=new(){Interval=TimeSpan.FromMilliseconds(650)};
 long photoFilmstripRevision;
 void BuildPhotoFilmstrip(){
  photoFilmstrip.Child=photoFilmstripRows;screen.Children.Add(photoFilmstrip);Panel.SetZIndex(photoFilmstrip,30);
  photoFilmstripTimer.Tick+=(_,_)=>HidePhotoFilmstrip(false);
 }
 void HidePhotoFilmstrip(bool immediate){
  photoFilmstripTimer.Stop();long revision=++photoFilmstripRevision;
  if(photoFilmstrip.Visibility!=Visibility.Visible)return;
  double opacity=photoFilmstrip.Opacity;photoFilmstrip.BeginAnimation(UIElement.OpacityProperty,null);
  if(immediate||!EffectsEnabled){photoFilmstrip.Opacity=0;photoFilmstrip.Visibility=Visibility.Collapsed;photoFilmstripRows.Children.Clear();return;}
  photoFilmstrip.Opacity=0;
  var fade=new DoubleAnimation(opacity,0,TimeSpan.FromMilliseconds(180));
  fade.Completed+=(_,_)=>{if(revision==photoFilmstripRevision){photoFilmstrip.Visibility=Visibility.Collapsed;photoFilmstripRows.Children.Clear();}};
  photoFilmstrip.BeginAnimation(UIElement.OpacityProperty,fade);
 }
 async Task FillPhotoFilmstripThumb(Entry item,WImage thumb,long rev){
  try{var result=await MediaThumbnail.Get(item);if(!closing&&rev==photoFilmstripRevision&&result.image!=null)thumb.Source=result.image;}catch{}
 }
 void ShowPhotoFilmstrip(){
  if(current?.Kind!="Photos"||browserOpen||slideshowTimer.IsEnabled)return;
  var rows=NavigationList().Where(e=>e.Kind=="Photos").ToList();int index=rows.FindIndex(e=>e.Location==current.Location);
  if(index<0||rows.Count<2)return;
  long rev=++photoFilmstripRevision;photoFilmstripTimer.Stop();
  photoFilmstripRows.Children.Clear();
  for(int i=Math.Max(0,index-5);i<=Math.Min(rows.Count-1,index+5);i++){
   var item=rows[i];bool active=i==index;
   var thumb=new WImage{Source=MediaThumbnail.Cached(item),Stretch=Stretch.UniformToFill};
   var cell=new Border{Width=active?46:36,Height=active?34:27,Margin=new Thickness(2,0,2,0),CornerRadius=new CornerRadius(3),ClipToBounds=true,BorderBrush=new SolidColorBrush(Color.FromArgb(active?(byte)240:(byte)45,255,255,255)),BorderThickness=new Thickness(active?1.5:.5),Opacity=active?1:.78,Background=Brushes.DimGray,Child=thumb};
   photoFilmstripRows.Children.Add(cell);if(thumb.Source==null)_=FillPhotoFilmstripThumb(item,thumb,rev);
  }
  double opacity=photoFilmstrip.Visibility==Visibility.Visible?photoFilmstrip.Opacity:0;
  photoFilmstrip.BeginAnimation(UIElement.OpacityProperty,null);photoFilmstrip.Visibility=Visibility.Visible;photoFilmstrip.Opacity=1;
  if(EffectsEnabled&&opacity<.99)photoFilmstrip.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(opacity,1,TimeSpan.FromMilliseconds(120)));
  photoFilmstripTimer.Start();
 }
 void QueuePhotoPrefsSave(){if(photoPrefsSaveTimer==null){photoPrefsSaveTimer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(500)};photoPrefsSaveTimer.Tick+=(_,_)=>{photoPrefsSaveTimer?.Stop();if(!closing)try{prefs.Save();}catch{}};}photoPrefsSaveTimer.Stop();photoPrefsSaveTimer.Start();} void PlayNow(Entry e,double? sessionPosition=null,bool pauseOnOpen=false){if(MtpUri.IsMtp(e.Location)){_=PlayMtpEntryAsync(e,sessionPosition,pauseOnOpen);return;}bool switchedPhoto=current?.Kind=="Photos"&&e.Kind=="Photos"&&current.Location!=e.Location;DebugEvent("load "+e.Kind);if(SkipMissingLocal(e))return;if(e.Kind=="Playlists"&&e.Uri.IsFile){_=ImportStream(e.Uri,true);return;}if(e.Kind=="IPTV / Streams"&&!SourceAccepted(e)){if(prefs.StreamSources.Any(s=>s.Entries.Any(x=>x.Location==e.Location))){status.Text=I18n.T("Enable / disable source");return;}_=ImportStream(e.Uri,true);return;}if(castName.Length>0&&((e.Kind=="Photos")!=(castPhotoPlayer!=null)))DisconnectCast(false);CancelSwipe();Interlocked.Increment(ref playbackGeneration);endHandled=false;observedPlayback=false;userPausedPlayback=false;audioClockPosition=0;audioClockChanged=DateTime.UtcNow;audioSeekUntil=DateTime.MinValue;lastPlayingPosition=0;lastPlayingLength=0;autoSubtitleAttempted=false;localSubtitleLoaded=false;originalSubtitle=null;onlineSubtitleResults.Clear();CancelSeekFade();section="Now playing";sourceScope="";expandedPlayer=true;mediaFilter="All media";folderFilter="";chosenIds.Clear();SaveProgress();startupPausePending=pauseOnOpen&&e.Kind!="Photos";startupPauseIssued=false;lastSaved=DateTime.MinValue;pendingResume=e.Kind=="Photos"?null:sessionPosition??(prefs.ResumeUnfinishedVideos&&e.Kind=="Videos"&&e.Uri.IsFile&&prefs.Resume.TryGetValue(e.Location,out var position)?(double?)position:null);enrichment?.Cancel();subtitles?.Cancel();ReleasePlaybackMedia();if(videoRotationLocation!=e.Location){videoQuarterTurns=0;videoRotationLocation=null;rotationSubtitle=null;}current=e;spectrumReader.Open(e.Kind=="Music"&&e.Uri.IsFile?e.Uri.LocalPath:null);ResetPhotoView();ResetVideoView();if(Environment.GetEnvironmentVariable("CI")!="true"&&e.Uri.IsFile){prefs.LastSession=e;prefs.LastSessionPosition=pendingResume??0;}history.RemoveAll(x=>x.Location==e.Location);history.Insert(0,e);NoteHabit(e);if(Environment.GetEnvironmentVariable("CI")!="true"&&e.Uri.IsFile){prefs.History.RemoveAll(x=>x.Location==e.Location);prefs.History.Insert(0,e);prefs.History=prefs.History.Take(200).ToList();if(e.Kind=="Photos")QueuePhotoPrefsSave();else prefs.Save();}pendingSeek=null;pausedMusicSeek=null;SetLyrics(new());lastLyric=-1;RestoreTiming(e);cover.Source=(e.Kind=="Music"?SongArtwork.Load(e.Location):null)??MediaThumbnail.Cached(e);image.Source=null;var edited=SavedSong(e);headline.Text=edited!=null&&edited.Length>0?edited[0]:Path.GetFileNameWithoutExtension(e.Name);artistLabel.Text=edited!=null&&edited.Length>1?edited[1]:" ";Render();if(e.Kind=="Photos"){Mode("photo");if(switchedPhoto)ShowPhotoFilmstrip();int gen=++photoLoadGen;string photoPath=e.Uri.LocalPath;status.Text=I18n.T("Photo");_=Task.Run(()=>{try{var bytes=File.ReadAllBytes(photoPath);Dispatcher.BeginInvoke(()=>{if(closing||gen!=photoLoadGen)return;try{var bmp=Bitmap(bytes);if(bmp!=null&&bmp.CanFreeze)bmp.Freeze();image.Source=bmp;status.Text=I18n.T("Photo");if(castPhotoPlayer!=null)SendCastPhoto();}catch(Exception ex){Console.WriteLine("PHOTO DECODE ERR: "+ex);status.Text=ex.Message;}});}catch(Exception ex){Dispatcher.BeginInvoke(()=>{if(closing||gen!=photoLoadGen)return;status.Text=ex.Message;});}});return;}Mode(e.Kind=="Music"?"music":"video");media=new Media(engine,e.Uri);if(e.Kind=="Videos"&&e.Uri.IsFile&&videoQuarterTurns!=0){media.AddOption(":avcodec-hw=none");media.AddOption(":video-filter=transform");media.AddOption(":transform-type="+(videoQuarterTurns*90));}status.Text=I18n.T("Opening ")+e.Name;
  if(e.Kind=="Music"||castName.Length>0){ApplyVolume();player.Play(media);ApplyVolume();}
  else{
   // Let WPF create and arrange the native video HWND before starting VLC.
   var generation=playbackGeneration;var requested=media;
   if(Environment.GetEnvironmentVariable("MEDIA_SMOKE_REPORT")!=null)requested.AddOption(":avcodec-hw=none");
   Dispatcher.BeginInvoke(DispatcherPriority.Loaded,new Action(()=>{
    if(closing||generation!=playbackGeneration||!ReferenceEquals(media,requested))return;
    screen.UpdateLayout();if(video.MediaPlayer!=player)video.MediaPlayer=player;
    ApplyVolume();player.Play(requested);ApplyVolume();ApplyVideoSizing();
   }));
  }
  _=Enrich(e);if(e.Kind=="Music")_=WarmSwipeNeighbors(playbackGeneration);}
 void Toggle(){if(prefs.DebugEnabled)DebugEvent("play/pause "+DebugVideoState());if(current==null){OpenFiles();return;}if(current.Kind=="Photos")return;CancelTrackTransition();if(startupPausePending){bool wasPausing=startupPauseIssued;startupPausePending=false;startupPauseIssued=false;userPausedPlayback=false;ApplyVolume();if(wasPausing)player.SetPause(false);return;}if(endHandled){Play(current);pendingResume=null;return;}if(player.IsPlaying){userPausedPlayback=true;player.SetPause(true);SaveSession();}else{userPausedPlayback=false;audioClockChanged=DateTime.UtcNow;if(player.State==VLCState.Paused)player.SetPause(false);else if(player.State==VLCState.Error||player.State==VLCState.Stopped){var item=current;var resume=pendingResume;Play(item);if(resume.HasValue)pendingResume=resume;}else if(player.State!=VLCState.Opening&&player.State!=VLCState.Buffering)player.Play();}}
 void Stop(){DisconnectCast(false);CancelSwipe();StopSlideshow();if(photoFocus)ExitPhotoFullscreen();Interlocked.Increment(ref playbackGeneration);endHandled=true;CancelTrackTransition();CancelSeekFade();expandedPlayer=false;SaveProgress();pendingSeek=null;pausedMusicSeek=null;pendingResume=null;startupPausePending=false;startupPauseIssued=false;enrichment?.Cancel();subtitles?.Cancel();ReleasePlaybackMedia();current=null;Mode("empty");status.Text=I18n.T("Ready");}
 void SetPlaybackList(IEnumerable<Entry> source,Entry item,bool mixed=false){explicitPlaybackList=true;mixedPlaybackList=mixed;playbackList.Clear();playbackList.AddRange(source.Where(e=>mixed||e.Kind==item.Kind).DistinctBy(e=>e.Location));if(!playbackList.Any(e=>e.Location==item.Location))playbackList.Insert(0,item);playedBack.Clear();playedForward.Clear();}
 List<Entry> NavigationList(){if(current==null)return explicitPlaybackList?playbackList:(playbackList.Count>0?playbackList:queue);if(explicitPlaybackList)return playbackList.Where(e=>(mixedPlaybackList||e.Kind==current.Kind)&&(e.Kind!="IPTV / Streams"||SourceAccepted(e))).ToList();var result=library.Concat(queue).Where(e=>e.Kind==current.Kind&&(e.Kind!="IPTV / Streams"||SourceAccepted(e))).DistinctBy(e=>e.Location).ToList();if(!result.Any(e=>e.Location==current.Location))result.Insert(0,current);return result;}
 void Next(){if(SlideshowActive&&current?.Kind=="Photos"){StepSlideshow(1);return;}NextCore(false);}
 void NextCore(bool automatic){var list=NavigationList();if(current==null){if(list.Count>0)TransitionTrack(list[0]);return;}if(automatic&&prefs.RepeatMode==RepeatMode.One){Play(current);pendingResume=null;return;}if(shuffle){Entry? target=null;if(playedForward.Count>0){var forward=playedForward[^1];playedForward.RemoveAt(playedForward.Count-1);if(mixedPlaybackList||forward.Kind==current.Kind)target=forward;}if(target==null){var candidates=Library.ShuffleCandidates(list,current,mixedPlaybackList);if(candidates.Count>0)target=candidates[Random.Shared.Next(candidates.Count)];}if(target!=null){playedBack.Add(current);Enqueue(new[]{target});if(automatic)Play(target);else TransitionTrack(target);}else if(prefs.RepeatMode==RepeatMode.All)Play(current);return;}var next=Library.NextEntry(list,current,prefs.RepeatMode,automatic,mixedPlaybackList);if(next!=null){Enqueue(new[]{next});if(automatic)Play(next);else TransitionTrack(next);}}
 void Previous(){if(SlideshowActive&&current?.Kind=="Photos"){StepSlideshow(-1);return;}if(current==null)return;var list=NavigationList();if(shuffle&&playedBack.Count>0){var prior=playedBack[^1];playedBack.RemoveAt(playedBack.Count-1);playedForward.Add(current);TransitionTrack(prior);return;}int i=list.FindIndex(x=>x.Location==current.Location);if(i>0){Enqueue(new[]{list[i-1]});TransitionTrack(list[i-1]);}else if(prefs.RepeatMode==RepeatMode.All&&list.Count>0)TransitionTrack(list[^1]);}
 void Favorite(){if(current==null)return;if(!prefs.Favorites.Add(current.Location))prefs.Favorites.Remove(current.Location);prefs.Save();Render();}
 void ApplyVideoSizing(){
  if(currentMode!="video"||video.MediaPlayer!=player||video.ActualWidth<1||video.ActualHeight<1)return;
  string ratio=$"{(int)Math.Round(video.ActualWidth)}:{(int)Math.Round(video.ActualHeight)}";
  try{player.AspectRatio=videoSizing=="stretch"?ratio:null;if(TryApplyVideoCrop())return;player.CropGeometry=videoSizing=="fill"?ratio:null;player.Scale=videoSizing=="original"?(float)videoZoom:videoZoom==1?0:(float)videoZoom;}catch{}
 }
 void BuildFullscreenToolbar(){
  var overlay=new Grid{Background=Brushes.Transparent};
  fullscreenToolbar.Background=fullscreenSurface;fullscreenToolbar.CornerRadius=new CornerRadius(14);fullscreenToolbar.Padding=new Thickness(12);fullscreenToolbar.Margin=new Thickness(24,0,24,20);fullscreenToolbar.VerticalAlignment=VerticalAlignment.Bottom;fullscreenToolbar.Visibility=Visibility.Collapsed;
  var stack=new StackPanel();fullscreenToolbar.Child=stack;overlay.Children.Add(fullscreenToolbar);
  var timeline=new DockPanel();fullscreenClock.Foreground=ink;fullscreenClock.VerticalAlignment=VerticalAlignment.Center;DockPanel.SetDock(fullscreenClock,Dock.Right);timeline.Children.Add(fullscreenClock);fullscreenSeek.Margin=new Thickness(6);StyleMacSlider(fullscreenSeek);fullscreenSeek.ValueChanged+=(_,_)=>{if(!fullscreenUpdating&&player.IsSeekable&&player.Length>0){WakeVideoToolbar();SeekTo(fullscreenSeek.Value*player.Length/1000.0);}};timeline.Children.Add(fullscreenSeek);stack.Children.Add(timeline);
  var row=new DockPanel();var controls=new StackPanel{Orientation=Orientation.Horizontal};DockPanel.SetDock(controls,Dock.Left);row.Children.Add(controls);
  Button ActionButton(string glyph,string label,Action action)=>IconButton(glyph,label,action);
  controls.Children.Add(ActionButton("previous","Previous",Previous));fullscreenPlay.Content=Glyph("play",accentInk,19);fullscreenPlay.Width=42;fullscreenPlay.Height=38;fullscreenPlay.Background=accent;fullscreenPlay.Foreground=accentInk;StyleButton(fullscreenPlay);fullscreenPlay.Click+=(_,_)=>Toggle();controls.Children.Add(fullscreenPlay);controls.Children.Add(ActionButton("stop","Stop",Stop));controls.Children.Add(ActionButton("next","Next",Next));controls.Children.Add(MakeRepeatButton());
  var tools=new StackPanel{Orientation=Orientation.Horizontal};DockPanel.SetDock(tools,Dock.Right);row.Children.Add(tools);
  tools.Children.Add(ActionButton("volume","Mute",ToggleMute));
  var vol=new Slider{Minimum=0,Maximum=100,Width=88,VerticalAlignment=VerticalAlignment.Center};vol.SetBinding(Slider.ValueProperty,new System.Windows.Data.Binding("Value"){Source=volume,Mode=System.Windows.Data.BindingMode.TwoWay});StyleMacSlider(vol);tools.Children.Add(vol);
  var fit=ActionButton("aspect","Video sizing",()=>{});fit.Click+=(_,_)=>ShowSizingMenu(fit);tools.Children.Add(fit);
  tools.Children.Add(ActionButton("cast","Cast / AirPlay",ShowCastDevices));tools.Children.Add(ActionButton("cc","Subtitles",SubtitleWindow));var timer=ActionButton("timer","Sleep timer",ShowSleepTimer);sleepButtons.Add(timer);tools.Children.Add(timer);tools.Children.Add(ActionButton("unfull","Exit video fullscreen",ToggleVideoFullscreen));
  fullscreenTitle.Foreground=ink;fullscreenTitle.TextTrimming=TextTrimming.CharacterEllipsis;fullscreenTitle.VerticalAlignment=VerticalAlignment.Center;row.Children.Add(fullscreenTitle);stack.Children.Add(row);
  overlay.PreviewMouseMove+=(_,_)=>WakeVideoToolbar();overlay.PreviewKeyDown+=RouteKey;ConfigureVideoMousePan(overlay);
  videoSwipeOverlay=overlay;video.Content=overlay;
  overlay.PreviewMouseRightButtonUp+=(_,e)=>{
   if(currentMode!="video"||current is not Entry item)return;
   WakeVideoToolbar();var menu=ViewedVideoMenu(item);menu.PlacementTarget=overlay;menu.Placement=PlacementMode.MousePoint;overlay.ContextMenu=menu;menu.IsOpen=true;e.Handled=true;
  };
  overlay.PreviewMouseWheel+=(_,e)=>{if(!IsGestureControl(e.OriginalSource as DependencyObject)&&IsDiscreteWheel(e.Delta)){SetVideoZoom(videoZoom*Math.Pow(1.15,e.Delta/120.0));e.Handled=true;}};
  videoIdleTimer.Tick+=(_,_)=>{
   if(!videoFocus)return;
   var point=System.Windows.Input.Mouse.GetPosition(overlay);if(point!=fullscreenMouse){fullscreenMouse=point;WakeVideoToolbar();}
   if(fullscreenToolbar.IsMouseOver||!player.IsPlaying)WakeVideoToolbar();else if(fullscreenVisible&&(DateTime.UtcNow-fullscreenActivity).TotalSeconds>=2.5)SetVideoToolbar(false);
  };
 }
 void SetVideoToolbar(bool show){
  if(fullscreenVisible==show)return;fullscreenVisible=show;
  fullscreenToolbar.BeginAnimation(UIElement.OpacityProperty,null);if(videoSwipeOverlay!=null)videoSwipeOverlay.Cursor=show?System.Windows.Input.Cursors.Arrow:System.Windows.Input.Cursors.None;
  if(show){fullscreenToolbar.Visibility=Visibility.Visible;fullscreenToolbar.IsHitTestVisible=true;fullscreenToolbar.Opacity=1;if(EffectsEnabled)fullscreenToolbar.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(0,1,TimeSpan.FromMilliseconds(180)));}
  else{fullscreenToolbar.IsHitTestVisible=false;if(EffectsEnabled){var fade=new DoubleAnimation(1,0,TimeSpan.FromMilliseconds(180));fade.Completed+=(_,_)=>{if(!fullscreenVisible)fullscreenToolbar.Visibility=Visibility.Collapsed;};fullscreenToolbar.BeginAnimation(UIElement.OpacityProperty,fade);}else fullscreenToolbar.Visibility=Visibility.Collapsed;}
 }
 void WakeVideoToolbar(){if(!videoFocus)return;fullscreenActivity=DateTime.UtcNow;if(fullscreenVisible)return;double extra=Math.Max(0,TransportHeightPreference(true)-1);fullscreenToolbar.Padding=new Thickness(12,12+extra*18,12,12+extra*18);if(fullscreenToolbar.Child is StackPanel stack&&stack.Children.Count>1&&stack.Children[1] is FrameworkElement row)row.Margin=new Thickness(0,7+extra*18,0,0);SetVideoToolbar(true);}
 void ToggleVideoFullscreen(){
  if(windowRoot==null)return;
  if(pipWindow!=null)ClosePiP();
  if(!videoFocus){
   if(currentMode!="video")return;
   priorSide=sideCol.Width;priorWindowState=WindowState;priorWindowStyle=WindowStyle;
   videoFocus=true;expandedPlayer=true;ResizeBrowser(false);sideCol.Width=new GridLength(0);videoSubtitleActions.Visibility=Visibility.Collapsed;WakeVideoToolbar();videoIdleTimer.Start();
   windowRoot.RowDefinitions[0].Height=new GridLength(0);windowRoot.RowDefinitions[2].Height=new GridLength(0);windowRoot.RowDefinitions[3].Height=new GridLength(0);
   playbackLayout.Margin=new Thickness(0);WindowStyle=WindowStyle.None;WindowState=WindowState.Maximized;
  }else{
   videoFocus=false;videoIdleTimer.Stop();SetVideoToolbar(false);if(videoSwipeOverlay!=null)videoSwipeOverlay.Cursor=System.Windows.Input.Cursors.Arrow;videoSubtitleActions.Visibility=Visibility.Collapsed;sideCol.Width=priorSide;
   windowRoot.RowDefinitions[0].Height=new GridLength(54);windowRoot.RowDefinitions[2].Height=new GridLength(98);windowRoot.RowDefinitions[3].Height=new GridLength(18);
   playbackLayout.Margin=new Thickness(0);WindowStyle=priorWindowStyle;WindowState=priorWindowState;
  }
  Dispatcher.BeginInvoke(new Action(ApplyVideoSizing));
 }
 double videoZoom=1;
 void SetVideoZoom(double value){if(currentMode!="video")return;videoZoom=Math.Clamp(value,1,10);if(videoZoom<=1)videoPanX=videoPanY=0;ApplyVideoSizing();}
 void ResetVideoView(){videoZoom=1;videoPanX=videoPanY=0;videoCropActive=false;if(currentMode=="video"&&video.MediaPlayer==player)try{ApplyVideoSizing();}catch{}}
 Window? pipWindow; Button? pipPlayButton;
 VideoView? pipView;
 bool pipAutomatic;
 DateTime pipCooldown=DateTime.MinValue;
 void TogglePiP(){if(pipWindow!=null)ClosePiP();else OpenPiP(false);}
 void OpenPiP(bool automatic){DebugEvent("PiP open");
  if(currentMode!="video"||pipWindow!=null||closing||castName.Length>0)return;
  if(videoFocus)ToggleVideoFullscreen();
  var view=new VideoView();
  var win=new Window{Title=I18n.T("Picture in picture"),Width=420,Height=245,MinWidth=240,MinHeight=150,WindowStyle=WindowStyle.None,ResizeMode=ResizeMode.CanResizeWithGrip,Topmost=true,ShowInTaskbar=false,Background=Brushes.Black,WindowStartupLocation=WindowStartupLocation.Manual,Left=SystemParameters.WorkArea.Right-440,Top=SystemParameters.WorkArea.Bottom-265,ShowActivated=!automatic};
  var overlay=new Grid{Background=Brushes.Transparent};var tools=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right,VerticalAlignment=VerticalAlignment.Top};var pipPlay=IconButton(player.IsPlaying?"pause":"play","Play / Pause",Toggle);pipPlay.Tag=player.IsPlaying?"pause":"play";pipPlayButton=pipPlay;tools.Children.Add(pipPlay);tools.Children.Add(IconButton("full","Exit picture in picture",ClosePiP));tools.Children.Add(IconButton("close","Close",ClosePiP));overlay.Children.Add(tools);tools.Opacity=0;overlay.MouseEnter+=(_,_)=>tools.Opacity=1;overlay.MouseLeave+=(_,_)=>tools.Opacity=0;
  overlay.PreviewMouseLeftButtonDown+=(_,e)=>{if(e.OriginalSource!=overlay||e.StylusDevice!=null)return;if(e.ClickCount==2){ClosePiP();e.Handled=true;return;}try{win.DragMove();}catch{}};
  ConfigurePiPGestures(win,overlay);view.Content=overlay;win.Content=view;pipWindow=win;pipView=view;pipAutomatic=automatic;
  win.Closed+=(_,_)=>{view.MediaPlayer=null;pipWindow=null;pipView=null;pipPlayButton=null;pipAutomatic=false;pipCooldown=DateTime.UtcNow.AddSeconds(2);if(!closing){video.MediaPlayer=player;Dispatcher.BeginInvoke(new Action(ApplyVideoSizing));}};
  try{video.MediaPlayer=null;view.MediaPlayer=player;win.Show();}catch{try{win.Close();}catch{}pipWindow=null;pipView=null;pipAutomatic=false;video.MediaPlayer=player;}
 }
 void ClosePiP(){DebugEvent("PiP close");if(pipWindow is Window win)win.Close();}
 readonly DispatcherTimer swipeIdle=new(){Interval=TimeSpan.FromMilliseconds(55)};
 double swipeX,swipeWidth,swipeLastDx;
 bool swipeRunning;
 long swipeLastEventTicks,swipeMomentumUntil;
 int swipeMomentumDirection;
 readonly TranslateTransform swipeMove=new(),swipePreviewMove=new();
 readonly Grid swipePreviewPage=new(){IsHitTestVisible=false,Visibility=Visibility.Collapsed,ClipToBounds=true};
 readonly Grid swipeVideoOutgoing=new(){IsHitTestVisible=false,Visibility=Visibility.Collapsed,ClipToBounds=true,Background=Brushes.Black};
 Panel? swipeHost;
 Grid? videoSwipeOverlay;
 HwndSource? videoSwipeSource;
 Entry? swipeTarget,pendingSwipe;
 int swipeDirection;
 long swipeStamp,swipeToken;
 FrameworkElement? swipeSurface;
 bool resumeSlideshowAfterSwipe;
 void ConfigureSwipeGestures(){
  swipePreviewPage.RenderTransform=swipePreviewMove;swipeVideoOutgoing.RenderTransform=swipeMove;
  swipeIdle.Tick+=(_,_)=>{swipeIdle.Stop();FinishSwipe();};
  preciseWheelIdle.Tick+=(_,_)=>{
   preciseWheelIdle.Stop();
   var dx=preciseWheelX;var dy=preciseWheelY;var axis=preciseWheelAxis;
   preciseWheelX=0;preciseWheelY=0;preciseWheelAxis=0;
   if(axis==1&&Math.Abs(dy)>=52&&Math.Abs(dy)>Math.Abs(dx)*1.4)CompleteVerticalGesture(dy);
  };
  void Attach(UIElement element){
   double verticalX=0,verticalY=0,videoRotationDelta=0;int axis=0;bool transformed=false;
   element.IsManipulationEnabled=true;
   element.ManipulationStarting+=(_,e)=>{if(!prefs.MediaGestures||browserOpen||current==null||showingTrackList||flippingTrackList||pipWindow!=null||IsGestureControl(e.OriginalSource as DependencyObject)){e.Cancel();return;}photoSnap.Reset();verticalX=verticalY=videoRotationDelta=0;axis=0;transformed=false;e.ManipulationContainer=element;e.Mode=System.Windows.Input.ManipulationModes.Translate|System.Windows.Input.ManipulationModes.Scale|System.Windows.Input.ManipulationModes.Rotate;};
   element.ManipulationDelta+=(_,e)=>{
    if(browserOpen||!prefs.MediaGestures||current==null)return;
    var d=e.DeltaManipulation;
    double scale=(Math.Abs(d.Scale.X)+Math.Abs(d.Scale.Y))/2;
    bool scaling=Math.Abs(scale-1)>.004, rotating=Math.Abs(d.Rotation)>.15;
    if(currentMode=="photo"&&(scaling||rotating||photoScale.ScaleX>1)){
     transformed=true;
     if(scaling||rotating){CancelSwipe();ZoomPhotoAt(photoScale.ScaleX*scale,element.TranslatePoint(e.ManipulationOrigin,screen));photoRotation.Angle=photoSnap.Step(photoRotation.Angle,d.Rotation);PanPhoto(d.Translation.X,d.Translation.Y);}
     else PanPhotoAtEdge(d.Translation.X,d.Translation.Y);
     e.Handled=true;
    }else if(currentMode=="video"&&(scaling||videoZoom>1||rotating||Math.Abs(videoRotationDelta)>1)){
     transformed=true;
     if(rotating&&current?.Uri.IsFile==true&&castName.Length==0){videoRotationDelta+=d.Rotation;CancelSwipe();}
     if(scaling){CancelSwipe();SetVideoZoom(videoZoom*scale);}else if(videoZoom>1)PanVideo(d.Translation.X,d.Translation.Y,true);e.Handled=true;
    }else if(!transformed){
     verticalX+=d.Translation.X;verticalY+=d.Translation.Y;
     if(axis==0){if(Math.Abs(verticalY)>=12&&Math.Abs(verticalY)>Math.Abs(verticalX)*1.5)axis=1;else if(Math.Abs(verticalX)>=12&&Math.Abs(verticalX)>=Math.Abs(verticalY))axis=-1;}
     if(axis==1)e.Handled=true;
     else if(axis==-1&&prefs.HorizontalSwipe){DragSwipe(swipeSurface==null?verticalX:d.Translation.X);e.Handled=true;}
    }
   };
   element.ManipulationCompleted+=(_,_)=>{
    photoSnap.Reset();
    if(currentMode=="video"&&Math.Abs(videoRotationDelta)>=45){int turns=(int)Math.Round(videoRotationDelta/90,MidpointRounding.AwayFromZero);videoRotationDelta=0;CancelSwipe();RotateLocalVideo(turns);axis=0;verticalX=verticalY=0;transformed=false;return;}
    if(!transformed&&axis==1&&Math.Abs(verticalY)>=64&&Math.Abs(verticalY)>Math.Abs(verticalX)*1.5)CompleteVerticalGesture(verticalY);
    else FinishSwipe();
    axis=0;verticalX=verticalY=0;transformed=false;
   };
  }
  Attach(screen);
  if(videoSwipeOverlay is Grid overlay){
   Attach(overlay);
   overlay.Loaded+=(_,_)=>{if(PresentationSource.FromVisual(overlay) is HwndSource source&&source!=videoSwipeSource&&source!=PresentationSource.FromVisual(this)){videoSwipeSource?.RemoveHook(MediaWindowMessage);videoSwipeSource=source;source.AddHook(MediaWindowMessage);}};
   overlay.Unloaded+=(_,_)=>{videoSwipeSource?.RemoveHook(MediaWindowMessage);videoSwipeSource=null;};
  }
 }
 IntPtr MediaWindowMessage(IntPtr hwnd,int msg,IntPtr wp,IntPtr lp,ref bool handled){
  if(msg==0x0219){int ev=(int)wp.ToInt64();if(ev is 0x8000 or 0x8004 or 0x0007)HandleWindowsDeviceChange();return IntPtr.Zero;}
  if(msg==0x020E&&browserOpen&&filtersScrollBar!=null&&filtersScrollBar.IsMouseOver){
   int hDelta=(short)((wp.ToInt64()>>16)&0xffff);
   if(hDelta!=0&&filtersScrollBar.ScrollableWidth>0){
    filtersScrollBar.ScrollToHorizontalOffset(Math.Clamp(filtersScrollBar.HorizontalOffset+hDelta*.75,0,filtersScrollBar.ScrollableWidth));
    handled=true;return IntPtr.Zero;
   }
  }
  if((msg!=0x020E&&msg!=0x020A)||browserOpen||current==null||(!screen.IsMouseOver&&videoSwipeOverlay?.IsMouseOver!=true)||showingTrackList||flippingTrackList||pipWindow!=null||IsGestureControl(System.Windows.Input.Mouse.DirectlyOver as DependencyObject))return IntPtr.Zero;
  int delta=(short)((wp.ToInt64()>>16)&0xffff);
  if(delta==0)return IntPtr.Zero;
  if(msg==0x020A&&IsDiscreteWheel(delta)){
   if(currentMode=="photo"){ZoomPhotoAt(photoScale.ScaleX*Math.Pow(1.15,delta/120.0),System.Windows.Input.Mouse.GetPosition(screen));handled=true;return IntPtr.Zero;}
   if(currentMode=="video"){SetVideoZoom(videoZoom*Math.Pow(1.15,delta/120.0));handled=true;return IntPtr.Zero;}
   return IntPtr.Zero;
  }
  if(!prefs.MediaGestures)return IntPtr.Zero;
  if(msg==0x020A){
   double fingerDy=PhysicalVerticalDelta(delta);
   if(currentMode=="photo"&&photoScale.ScaleX>1){PanPhoto(0,fingerDy*.95);handled=true;return IntPtr.Zero;}
   if(currentMode=="video"&&videoZoom>1){PanVideo(0,fingerDy*.95,false);handled=true;return IntPtr.Zero;}
   // If a horizontal swipe is already active or locked, ignore stray diagonal vertical wheel events.
   if(swipeSurface!=null||swipeRunning||preciseWheelAxis==-1){handled=true;return IntPtr.Zero;}
   if(Environment.TickCount64<verticalGestureSuppressUntil){preciseWheelIdle.Stop();preciseWheelIdle.Start();handled=true;return IntPtr.Zero;}
   preciseWheelY+=fingerDy*.9;
   if(preciseWheelAxis==0&&Math.Abs(preciseWheelY)>=14&&Math.Abs(preciseWheelY)>Math.Abs(preciseWheelX)*1.4)preciseWheelAxis=1;
   preciseWheelIdle.Stop();preciseWheelIdle.Start();
   handled=true;return IntPtr.Zero;
  }
  // WM_MOUSEHWHEEL (0x020E): normalized physical horizontal finger motion (+X right, -X left).
  double fingerDx=PhysicalHorizontalDelta(delta);
  if(currentMode=="photo"&&photoScale.ScaleX>1){PanPhotoAtEdge(fingerDx*.95,0);swipeIdle.Stop();swipeIdle.Start();handled=true;return IntPtr.Zero;}
  if(currentMode=="video"&&videoZoom>1){PanVideo(fingerDx*.95,0,true);swipeIdle.Stop();swipeIdle.Start();handled=true;return IntPtr.Zero;}
  if(currentMode=="video"&&castName.Length>0)return IntPtr.Zero;
  if(!prefs.HorizontalSwipe)return IntPtr.Zero;
  if(preciseWheelAxis==1){handled=true;return IntPtr.Zero;}
  long now=Environment.TickCount64;
  // Suppress trailing OS touchpad inertia/momentum after a completed swipe so one flick never skips two items.
  if(now<swipeMomentumUntil&&swipeSurface==null&&Math.Sign(fingerDx)==swipeMomentumDirection){
   handled=true;return IntPtr.Zero;
  }
  preciseWheelX+=fingerDx*1.0;
  if(preciseWheelAxis==0&&Math.Abs(preciseWheelX)>=8&&Math.Abs(preciseWheelX)>=Math.Abs(preciseWheelY)*1.2){preciseWheelAxis=-1;preciseWheelY=0;preciseWheelIdle.Stop();}
  if(preciseWheelAxis==-1||swipeSurface!=null){
   DragSwipe(fingerDx*1.0);swipeIdle.Stop();swipeIdle.Start();
  }else{
   preciseWheelIdle.Stop();preciseWheelIdle.Start();
  }
  handled=true;return IntPtr.Zero;
 }
 Entry? SwipeNeighbor(int direction){
  if(current==null)return null;
  if(currentMode=="photo"&&(SlideshowActive||resumeSlideshowAfterSwipe)){int destination=SlideshowTarget(direction);return destination>=0&&destination<slideshowNavigator.Rows.Count&&destination!=slideshowNavigator.CurrentIndex?slideshowNavigator.Rows[destination]:null;}
  var list=NavigationList();
  if(shuffle&&currentMode!="photo"){
   if(direction<0&&playedBack.Count>0)return playedBack[^1];
   if(direction>0){if(playedForward.Count>0)return playedForward[^1];var options=Library.ShuffleCandidates(list,current,mixedPlaybackList);return options.Count>0?options[Random.Shared.Next(options.Count)]:null;}
  }
  int index=list.FindIndex(e=>e.Location==current.Location),next=index+direction;
  if(next<0||next>=list.Count)next=prefs.RepeatMode==RepeatMode.All&&list.Count>1?(next<0?list.Count-1:0):-1;
  return next>=0&&next<list.Count&&list[next].Location!=current.Location?list[next]:null;
 }
 Grid SwipeCard(Entry item,BitmapSource? art,bool outgoing=false){
  var page=new Grid{Background=item.Kind=="Music"?Brushes.Transparent:Brushes.Black};
  if(item.Kind=="Music"){
   var body=new StackPanel{Margin=new Thickness(10),VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Stretch};
   var fallback=Glyph("music",Brushes.White,76,1.65);fallback.Visibility=art==null?Visibility.Visible:Visibility.Collapsed;body.Children.Add(AlbumVisual(new WImage{Source=art},fallback));
   body.Children.Add(FixedMusicLabel(new TextBlock{Text=SongTitle(item),FontSize=headline.FontSize,FontWeight=headline.FontWeight,Foreground=ink},34,new Thickness(6,12,6,3)));
   var artist=SongArtist(item);body.Children.Add(FixedMusicLabel(new TextBlock{Text=string.IsNullOrEmpty(artist)?" ":artist,FontSize=artistLabel.FontSize,Foreground=artistLabel.Foreground},20,new Thickness(6,0,6,0)));
   var actions=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Center,Margin=new Thickness(0,5,0,0)};
   actions.Children.Add(IconButton("heart","Favorites",()=>{}));actions.Children.Add(IconButton("list","Show media list",()=>{}));actions.Children.Add(IconButton("pencil","Edit song information",()=>{}));body.Children.Add(actions);page.Children.Add(body);
  }else if(art!=null){page.Children.Add(new WImage{Source=art,Stretch=Stretch.Uniform});}
  else{page.Children.Add(new TextBlock{Text=item.Name,FontSize=20,Foreground=Brushes.White,TextAlignment=TextAlignment.Center,TextWrapping=TextWrapping.Wrap,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(20)});}
  return page;
 }
 async Task WarmSwipeNeighbors(long generation){
  try{await Task.Delay(250);if(closing||generation!=playbackGeneration||current?.Kind!="Music"||shuffle)return;var neighbors=new[]{SwipeNeighbor(-1),SwipeNeighbor(1)};foreach(var item in neighbors){if(closing||generation!=playbackGeneration)return;if(item?.Kind=="Music"&&item.Uri.IsFile)await MediaThumbnail.Get(item);}}catch{}
 }
 async Task PrepareSwipeCard(Entry item,long token){
  try{var art=(await MediaThumbnail.Get(item)).image;if(art!=null&&token==swipeToken&&!swipeRunning&&swipeTarget?.Location==item.Location&&swipePreviewPage.Children.Count>0){swipePreviewPage.Children.Clear();swipePreviewPage.Children.Add(SwipeCard(item,art));}}catch{}
 }
 void DragSwipe(double dx){
  if(current==null||browserOpen||showingTrackList||flippingTrackList||Math.Abs(dx)<.01)return;
  if(swipeRunning)return; // Never interrupt an active settle slide with trailing touchpad momentum.
  swipeLastDx=dx;swipeLastEventTicks=Environment.TickCount64;
  if(swipeSurface==null){
   swipeSurface=currentMode=="photo"?image:currentMode=="music"?musicFaces:currentMode=="video"&&castName.Length==0?videoSwipeOverlay:null;
   if(swipeSurface==null)return;
   swipeHost=currentMode=="photo"?screen:currentMode=="music"?musicFaces.Parent as Panel:videoSwipeOverlay;
   if(swipeHost==null){swipeSurface=null;return;}
   swipeWidth=Math.Max(1,swipeSurface.ActualWidth);swipeX=0;swipeStamp=playbackGeneration;
   swipeHost.Children.Add(swipePreviewPage);Panel.SetZIndex(swipePreviewPage,20);
   if(currentMode=="music")musicFaces.RenderTransform=swipeMove;
   if(currentMode=="photo"&&image.RenderTransform is TransformGroup g&&!g.Children.Contains(swipeMove))g.Children.Add(swipeMove);
   if(currentMode=="video"&&EffectsEnabled){swipeVideoOutgoing.Children.Clear();swipeVideoOutgoing.Children.Add(SwipeCard(current,MediaThumbnail.Cached(current),true));swipeHost.Children.Add(swipeVideoOutgoing);Panel.SetZIndex(swipeVideoOutgoing,19);swipeVideoOutgoing.Visibility=Visibility.Visible;}
   if(slideshowTimer.IsEnabled){resumeSlideshowAfterSwipe=true;slideshowTimer.Stop();}
  }
  swipeX+=dx;
  if(Math.Abs(swipeX)<6&&swipeDirection==0)return;
  int direction=swipeX<0?1:-1;
  if(direction!=swipeDirection){
   swipeDirection=direction;swipeTarget=SwipeNeighbor(direction);
   long token=++swipeToken;swipePreviewPage.Children.Clear();
   if(swipeTarget is Entry item&&EffectsEnabled){var art=MediaThumbnail.Cached(item);swipePreviewPage.Children.Add(SwipeCard(item,art));if(art==null&&item.Uri.IsFile)_=PrepareSwipeCard(item,token);}
  }
  if(!EffectsEnabled)return;
  double offset=Math.Clamp(swipeX,-swipeWidth,swipeWidth)*(swipeTarget==null?.16:1);swipeMove.X=offset;
  swipePreviewPage.Visibility=swipeTarget!=null?Visibility.Visible:Visibility.Collapsed;swipePreviewMove.X=direction*swipeWidth+offset;
 }
 void CancelSwipe(){
  ++swipeToken;swipeIdle.Stop();swipeRunning=false;pendingSwipe=null;preciseWheelX=0;preciseWheelY=0;preciseWheelAxis=0;
  swipeMove.BeginAnimation(TranslateTransform.XProperty,null);swipePreviewMove.BeginAnimation(TranslateTransform.XProperty,null);swipeMove.X=swipePreviewMove.X=0;
  swipeHost?.Children.Remove(swipePreviewPage);swipeHost?.Children.Remove(swipeVideoOutgoing);swipePreviewPage.Visibility=swipeVideoOutgoing.Visibility=Visibility.Collapsed;swipePreviewPage.Children.Clear();swipeVideoOutgoing.Children.Clear();
  swipeX=0;swipeDirection=0;swipeTarget=null;swipeSurface=null;swipeHost=null;swipeLastDx=0;
  if(resumeSlideshowAfterSwipe){resumeSlideshowAfterSwipe=false;if(currentMode=="photo")slideshowTimer.Start();}
 }
 void CompleteSwipe(){
  var target=pendingSwipe;var stamp=swipeStamp;int direction=swipeDirection;bool resume=resumeSlideshowAfterSwipe;resumeSlideshowAfterSwipe=false;
  if(target!=null){swipeMomentumDirection=-direction;swipeMomentumUntil=Environment.TickCount64+160;}
  CancelSwipe();
  if(resume&&currentMode=="photo"){slideshowTimer.Start();if(target!=null&&stamp==playbackGeneration)StepSlideshow(direction);return;}
  if(target!=null&&stamp==playbackGeneration&&current!=null){
   if(shuffle&&currentMode!="photo"){if(direction>0){if(playedForward.Count>0&&playedForward[^1].Location==target.Location)playedForward.RemoveAt(playedForward.Count-1);else playedForward.Clear();playedBack.Add(current);}else if(playedBack.Count>0&&playedBack[^1].Location==target.Location){playedBack.RemoveAt(playedBack.Count-1);playedForward.Add(current);}}
   if(!queue.Any(e=>e.Location==target.Location))queue.Add(target);
   Play(target);
  }
  if(resume&&currentMode=="photo")StartSlideshow();
 }
 void FinishSwipe(){
  preciseWheelX=0;preciseWheelY=0;preciseWheelAxis=0;
  if(swipeRunning||swipeSurface==null)return;
  if(swipeDirection==0){CancelSwipe();return;}
  // Match macOS release thresholds: music & photo commit lightly (0.48 scale, capped at 420px width)
  // plus velocity-assisted flick commit so quick two-finger glides feel effortless.
  bool shortSwipe=currentMode is "music" or "photo";
  double releaseWidth=shortSwipe?Math.Min(swipeWidth,420):swipeWidth;
  double threshold=Math.Max(40,Math.Min(90,releaseWidth*.17))*(shortSwipe?.48:1.0);
  bool fastFlick=Math.Abs(swipeLastDx)>=14&&Math.Sign(swipeLastDx)==-swipeDirection&&Math.Abs(swipeX)>=threshold*.6;
  pendingSwipe=(Math.Abs(swipeX)>=threshold||fastFlick)?swipeTarget:null;swipeRunning=true;
  if(!EffectsEnabled){CompleteSwipe();return;}
  double to=pendingSwipe==null?0:-swipeDirection*swipeWidth;
  double remaining=Math.Abs(to-swipeMove.X)/swipeWidth;
  var duration=TimeSpan.FromMilliseconds(Math.Clamp(110+remaining*90,110,200));
  long token=++swipeToken;
  var ease=new CubicEase{EasingMode=EasingMode.EaseOut};
  var motion=new DoubleAnimation(swipeMove.X,to,duration){EasingFunction=ease};
  motion.Completed+=(_,_)=>{if(token==swipeToken)CompleteSwipe();};
  swipePreviewMove.BeginAnimation(TranslateTransform.XProperty,new DoubleAnimation(swipePreviewMove.X,swipeDirection*swipeWidth+to,duration){EasingFunction=ease});
  swipeMove.BeginAnimation(TranslateTransform.XProperty,motion);
 }
 MediaPlayer? backgroundPlayer;
 Media? backgroundMedia;
 int backgroundIndex=-1;
 long backgroundGeneration;
 void ChoosePhotoMusic(){
  if(currentMode!="photo")return;
  var win=new Window{Title=I18n.T("Choose background music…"),Owner=this,Width=620,Height=510,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(12)};win.Content=dock;var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);var query=new TextBox{Margin=new Thickness(4)};top.Children.Add(query);
  var all=library.Concat(queue).Concat(prefs.SlideshowMusic).Where(e=>e.Kind=="Music"&&e.Uri.IsFile&&File.Exists(e.Uri.LocalPath)&&MediaVisible(e)).DistinctBy(e=>e.Location).OrderBy(e=>e.Name,StringComparer.CurrentCultureIgnoreCase).ToList();
  var selected=prefs.SlideshowMusic.Select(e=>e.Location).ToHashSet();var list=new ListBox();var footer=new WrapPanel();DockPanel.SetDock(footer,Dock.Bottom);dock.Children.Add(footer);dock.Children.Add(list);
  IEnumerable<Entry> Visible()=>all.Select(e=>(entry:e,rank:Library.MatchRank(e.Name+" "+SongTitle(e)+" "+SongArtist(e),query.Text))).Where(row=>row.rank.HasValue).OrderBy(row=>row.rank).Select(row=>row.entry);
  void Fill(){list.Items.Clear();foreach(var item in Visible()){var check=new CheckBox{Content=SongTitle(item)+" · "+SongArtist(item),IsChecked=selected.Contains(item.Location),Margin=new Thickness(4)};check.Checked+=(_,_)=>selected.Add(item.Location);check.Unchecked+=(_,_)=>selected.Remove(item.Location);list.Items.Add(check);}}
  query.TextChanged+=(_,_)=>Fill();footer.Children.Add(B("Select all visible files",()=>{foreach(var item in Visible())selected.Add(item.Location);Fill();}));footer.Children.Add(B("Clear selection",()=>{selected.Clear();Fill();}));
  footer.Children.Add(B("Import files",()=>{var picker=new OpenFileDialog{Multiselect=true,Filter=I18n.T("Music")+"|*.mp3;*.wav;*.flac;*.m4a;*.aac;*.ogg;*.opus;*.aiff;*.wma"};if(picker.ShowDialog(win)!=true)return;foreach(var path in picker.FileNames){var item=Entry.From(new Uri(Path.GetFullPath(path)));if(item.Kind!="Music")continue;if(!all.Any(e=>e.Location==item.Location))all.Add(item);selected.Add(item.Location);}Fill();}));
  footer.Children.Add(B("Play background music",()=>{prefs.SlideshowMusic=all.Where(e=>selected.Contains(e.Location)).ToList();prefs.Save();StopPhotoMusic();if(prefs.SlideshowMusic.Count>0)NextPhotoMusic();win.Close();}));Fill();win.ShowDialog();
 }
 void NextPhotoMusic(){
  if(closing||currentMode!="photo"||prefs.SlideshowMusic.Count==0)return;
  for(int i=0;i<prefs.SlideshowMusic.Count;i++){
   backgroundIndex=(backgroundIndex+1)%prefs.SlideshowMusic.Count;
   var item=prefs.SlideshowMusic[backgroundIndex];if(!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath))continue;
   if(backgroundPlayer==null){backgroundPlayer=new MediaPlayer(engine);backgroundPlayer.EndReached+=(_,_)=>{long generation=Interlocked.Read(ref backgroundGeneration);Dispatcher.BeginInvoke(new Action(()=>{if(generation==backgroundGeneration&&currentMode=="photo"&&!closing)NextPhotoMusic();}));};}
   Interlocked.Increment(ref backgroundGeneration);backgroundPlayer.Stop();backgroundMedia?.Dispose();backgroundMedia=new Media(engine,item.Uri);backgroundPlayer.Volume=(int)volume.Value;backgroundPlayer.Play(backgroundMedia);return;
  }
  StopPhotoMusic();
 }
 void StopPhotoMusic(){Interlocked.Increment(ref backgroundGeneration);if(backgroundPlayer!=null)backgroundPlayer.Stop();backgroundMedia?.Dispose();backgroundMedia=null;backgroundIndex=-1;}
 RendererDiscoverer? rendererDiscovery;
 readonly Dictionary<string,RendererItem> castDevices=new();
 string castName="",castDeviceKey="",castStatus="";
 DateTime? castDeadline;
 double castStartPosition;
 MediaPlayer? castPhotoPlayer;
 Media? castPhotoMedia;
 string? castPhotoPath;
 double? castPosition;
 bool CanCast(RendererItem device)=>current is Entry item&&item.Kind!="Playlists"&&(item.Kind=="Music"?device.CanRenderAudio:device.CanRenderVideo);
 void StartCastDiscovery(){
  if(rendererDiscovery!=null)return;
  try{var discovery=new RendererDiscoverer(engine);rendererDiscovery=discovery;
   discovery.ItemAdded+=(_,e)=>{var item=e.RendererItem;Dispatcher.BeginInvoke(new Action(()=>{if(closing||rendererDiscovery!=discovery){item.Dispose();return;}var key=item.Type+":"+item.Name;if(castDevices.ContainsKey(key)){item.Dispose();return;}castDevices[key]=item;}));};
   discovery.ItemDeleted+=(_,e)=>{var item=e.RendererItem;Dispatcher.BeginInvoke(new Action(()=>{try{var key=item.Type+":"+item.Name;if(castDevices.Remove(key,out var removed))removed.Dispose();}finally{item.Dispose();}}));};
   if(!discovery.Start()){discovery.Dispose();rendererDiscovery=null;castStatus=I18n.T("Cast discovery unavailable");status.Text=castStatus;}
  }catch(Exception ex){castStatus=ex.Message;status.Text=castStatus;rendererDiscovery?.Dispose();rendererDiscovery=null;}
 }
 void ShowCastDevices()=>ShowTvAndCastOutputDialog();
 void ConnectCast(RendererItem device){
  if(current is not Entry item||!CanCast(device)){castStatus=I18n.T("Unsupported media type on device");return;}
  string key=device.Type+":"+device.Name;if(key==castDeviceKey)return;
  if(pipWindow!=null)ClosePiP();
  var position=castPosition??(castDeadline!=null?Math.Max(castStartPosition,player.Time/1000.0):player.Time/1000.0);
  if(castName.Length>0)DisconnectCast(false);
  if(item.Kind=="Photos"){
   castPhotoPlayer??=new MediaPlayer(engine);castPhotoPlayer.Stop();
   if(!castPhotoPlayer.SetRenderer(device)){castPhotoPlayer.Dispose();castPhotoPlayer=null;castStatus=I18n.T("Cannot start Cast");status.Text=castStatus;return;}
   castName=device.Name;castDeviceKey=key;SendCastPhoto();return;
  }
  Interlocked.Increment(ref playbackGeneration);player.Stop();
  if(!player.SetRenderer(device)){player.SetRenderer(null);Play(item);castPosition=item.Uri.IsFile&&position>0?position:null;castStatus=I18n.T("Cannot start Cast");status.Text=castStatus;return;}
  castName=device.Name;castDeviceKey=key;castStartPosition=Math.Max(0,position);castDeadline=DateTime.UtcNow.AddSeconds(25);
  castStatus=I18n.T("Connecting to Cast device");Play(item);castPosition=item.Uri.IsFile&&position>0?position:null;
 }
 void SendCastPhoto()=>SendCastPhotoAsync();
 bool PollCast(){
  if(castName.Length==0)return false;
  var remote=castPhotoPlayer??player;
  if(remote.State==VLCState.Error||(castDeadline is DateTime deadline&&DateTime.UtcNow>=deadline&&!remote.IsPlaying)){FailCast(I18n.T(castPhotoPlayer!=null?"Photo Cast failed":"Cast playback failed"));return true;}
  if(castDeadline!=null&&remote.IsPlaying){castDeadline=null;castStatus=I18n.T(castPhotoPlayer!=null?"Sending photo (experimental)":"Sending media to Cast device");}
  return false;
 }
 void FailCast(string message){DisconnectCast(true);castStatus=message;status.Text=message;}
 void DisconnectCast(bool resume){
  if(castName.Length==0)return;
  var pos=castPosition??(castDeadline!=null?Math.Max(castStartPosition,player.Time/1000.0):player.Time/1000.0);
  castName="";castDeviceKey="";castPosition=null;castDeadline=null;castStartPosition=0;
  if(castPhotoPlayer!=null){castPhotoPlayer.Stop();castPhotoPlayer.SetRenderer(null);castPhotoMedia?.Dispose();castPhotoMedia=null;if(castPhotoPath!=null)try{File.Delete(castPhotoPath);}catch{}castPhotoPath=null;castPhotoPlayer.Dispose();castPhotoPlayer=null;}
  else{var item=current;Interlocked.Increment(ref playbackGeneration);player.Stop();player.SetRenderer(null);if(resume&&item!=null&&item.Kind!="Photos"){Play(item);castPosition=item.Uri.IsFile&&pos>0?pos:null;}}
  castStatus=I18n.T("Cast disconnected");status.Text=castStatus;
 }
 readonly DispatcherTimer slideshowTimer=new();
 readonly ScaleTransform photoScale=new(1,1);
 readonly RotateTransform photoRotation=new();
 readonly QuarterTurnSnap photoSnap=new();
 readonly TranslateTransform photoPan=new();
 bool photoFocus,photoDragging;
 Point photoDragStart;
 GridLength photoPriorSide;
 WindowStyle photoPriorStyle;
 WindowState photoPriorState;
 ResizeMode photoPriorResize;
 void ConfigurePhotoGestures(){
  ConfigurePhotoDoubleTap();var transforms=new TransformGroup();transforms.Children.Add(photoScale);transforms.Children.Add(photoRotation);transforms.Children.Add(photoPan);image.RenderTransformOrigin=new Point(.5,.5);image.RenderTransform=transforms;
  image.PreviewMouseWheel+=(_,e)=>{if(IsDiscreteWheel(e.Delta)){ZoomPhotoAt(photoScale.ScaleX*Math.Pow(1.15,e.Delta/120.0),e.GetPosition(screen));e.Handled=true;}};
  image.PreviewMouseLeftButtonDown+=(_,e)=>{if(e.StylusDevice!=null)return;if(e.ClickCount==2){FullScreen();e.Handled=true;return;}if(photoScale.ScaleX<=1)return;photoDragStart=e.GetPosition(screen);photoDragging=image.CaptureMouse();e.Handled=photoDragging;};
  image.PreviewMouseMove+=(_,e)=>{if(!photoDragging||!image.IsMouseCaptured)return;var p=e.GetPosition(screen);PanPhoto(p.X-photoDragStart.X,p.Y-photoDragStart.Y);photoDragStart=p;};
  image.PreviewMouseLeftButtonUp+=(_,_)=>{photoDragging=false;image.ReleaseMouseCapture();};
  image.LostMouseCapture+=(_,_)=>photoDragging=false;
  image.MouseRightButtonUp+=(_,e)=>{if(current is Entry item&&item.Kind=="Photos"){image.ContextMenu=ViewedPhotoMenu(item);image.ContextMenu.PlacementTarget=image;image.ContextMenu.IsOpen=true;e.Handled=true;}};
  slideshowTimer.Tick+=(_,_)=>StepSlideshow(1);
 }
 void SetPhotoZoom(double zoom){photoScale.ScaleX=photoScale.ScaleY=Math.Clamp(zoom,1,10);if(photoScale.ScaleX==1)photoPan.X=photoPan.Y=0;else PanPhoto(0,0);QueueTvDisplaySync();}
 void PanPhoto(double x,double y){
  double width=image.ActualWidth,height=image.ActualHeight;
  if(image.Source is BitmapSource bitmap&&bitmap.PixelWidth>0&&bitmap.PixelHeight>0&&width>0&&height>0){
   double fit=Math.Min(width/bitmap.PixelWidth,height/bitmap.PixelHeight);
   width=bitmap.PixelWidth*fit;height=bitmap.PixelHeight*fit;
  }
  double angle=photoRotation.Angle*Math.PI/180,c=Math.Abs(Math.Cos(angle)),sn=Math.Abs(Math.Sin(angle));
  double maxX=Math.Max(0,((width*c+height*sn)*photoScale.ScaleX-screen.ActualWidth)/2),maxY=Math.Max(0,((width*sn+height*c)*photoScale.ScaleY-screen.ActualHeight)/2);
  photoPan.X=Math.Clamp(photoPan.X+x,-maxX,maxX);photoPan.Y=Math.Clamp(photoPan.Y+y,-maxY,maxY);QueueTvDisplaySync();
 }
 void RotatePhoto(double degrees){if(currentMode!="photo")return;photoSnap.Reset();photoRotation.Angle=(photoRotation.Angle+degrees)%360;photoPan.X=photoPan.Y=0;QueueTvDisplaySync();}
 void ResetPhotoView(){photoSnap.Reset();photoScale.ScaleX=photoScale.ScaleY=1;photoRotation.Angle=0;photoPan.X=photoPan.Y=0;QueueTvDisplaySync();}
 void StartSlideshow()=>StartSlideshowEngine();
 void StopSlideshow()=>StopSlideshowEngine();
 void SlideshowOptions()=>ShowSlideshowSheet();
 void EnterPhotoFullscreen(){if(windowRoot==null||photoFocus||currentMode!="photo")return;photoPriorSide=sideCol.Width;photoPriorStyle=WindowStyle;photoPriorState=WindowState;photoPriorResize=ResizeMode;photoFocus=true;expandedPlayer=true;ResizeBrowser(false);sideCol.Width=new GridLength(0);windowRoot.RowDefinitions[0].Height=new GridLength(0);windowRoot.RowDefinitions[2].Height=new GridLength(0);windowRoot.RowDefinitions[3].Height=new GridLength(0);WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;WindowState=WindowState.Maximized;EnsurePhotoFullscreenToolbar();WakePhotoToolbar();photoIdleTimer.Start();}
 void ExitPhotoFullscreen(){if(!photoFocus||windowRoot==null)return;photoFocus=false;photoIdleTimer.Stop();SetPhotoToolbar(false);sideCol.Width=photoPriorSide;windowRoot.RowDefinitions[0].Height=new GridLength(54);windowRoot.RowDefinitions[2].Height=new GridLength(98);windowRoot.RowDefinitions[3].Height=new GridLength(18);ResizeMode=photoPriorResize;WindowStyle=photoPriorStyle;WindowState=photoPriorState;}
 Border? mainTransport;
 double transportScale=1;
 double TransportButtonPreference(bool full){double v=full?prefs.FullscreenTransportButtonScale:prefs.WindowTransportButtonScale;return Math.Clamp(double.IsFinite(v)?v:1,.7,2.0);}
 double TransportHeightPreference(bool full){double v=full?prefs.FullscreenTransportHeightScale:prefs.WindowTransportHeightScale;return Math.Clamp(double.IsFinite(v)?v:1,.9,2.0);}
 bool transportScaleQueued;
 void QueueTransportScale(){
  if(closing||transportScaleQueued)return;
  transportScaleQueued=true;
  Dispatcher.BeginInvoke(DispatcherPriority.Background,new Action(()=>{
   transportScaleQueued=false;if(closing)return;
   UpdateTransportScale();UpdateSpectrumLayout();
  }));
 }
 void UpdateTransportScale(){
  if(mainTransport==null||windowRoot==null||videoFocus||photoFocus)return;
  // WPF ActualWidth/Height are device-independent pixels; WPF applies monitor DPI.
  double width=windowRoot.ActualWidth,height=windowRoot.ActualHeight;
  if(width<=0||height<=0)return;
  double scale=Math.Clamp(Math.Min(width/1280.0,height/800.0),.78,fullscreen?1.65:1.30);
  double baseHeight=fullscreen?Math.Max(82,88*TransportHeightPreference(true)):Math.Max(92,98*TransportHeightPreference(false));
  double budget=Math.Max(1,Math.Min(height*.42,height-(fullscreen?200:250)));
  scale=Math.Max(.1,Math.Min(scale*TransportButtonPreference(fullscreen),Math.Min(width/790,budget/(baseHeight+(fullscreen?12:0)))));
  transportScale=scale;
  UpdateTransportRowSpacing();
  if(mainTransport.LayoutTransform is not ScaleTransform old||Math.Abs(old.ScaleX-scale)>.005){
   var transform=new ScaleTransform(scale,scale);transform.Freeze();mainTransport.LayoutTransform=transform;
  }
  if(fullscreen){
   mainTransport.Height=Math.Max(82,88*TransportHeightPreference(true));
   mainTransport.MaxWidth=Math.Max(1,Math.Min(width/scale-36,1120));
   mainTransport.HorizontalAlignment=HorizontalAlignment.Center;
  }else{
   mainTransport.Height=double.NaN;
   mainTransport.MaxWidth=double.PositiveInfinity;
   mainTransport.HorizontalAlignment=HorizontalAlignment.Stretch;
   double row=Math.Max(92,98*TransportHeightPreference(false))*scale;
   if(Math.Abs(windowRoot.RowDefinitions[2].Height.Value-row)>.5)windowRoot.RowDefinitions[2].Height=new GridLength(row);
  }
 }
 readonly DispatcherTimer musicIdleTimer=new(){Interval=TimeSpan.FromMilliseconds(100)};
 bool musicToolbarVisible;
 DateTime musicActivity;
 Point musicLastMouse;
 GridLength musicPriorSide;
 WindowStyle musicPriorStyle;
 WindowState musicPriorState;
 void FullScreen(){
  if(fullscreen){ExitMusicFullscreen();return;}
  if(currentMode=="video"){ToggleVideoFullscreen();return;}
  if(currentMode=="photo"){if(photoFocus)ExitPhotoFullscreen();else EnterPhotoFullscreen();return;}
  if(currentMode!="music"||windowRoot==null||mainTransport==null)return;
  musicPriorSide=sideCol.Width;musicPriorStyle=WindowStyle;musicPriorState=WindowState;
  SeedFullscreenLyricTypography();fullscreen=true;expandedPlayer=true;ResizeBrowser(false);sideCol.Width=new GridLength(0);
  windowRoot.RowDefinitions[0].Height=new GridLength(0);windowRoot.RowDefinitions[2].Height=new GridLength(0);windowRoot.RowDefinitions[3].Height=new GridLength(0);
  Grid.SetRow(mainTransport,1);Panel.SetZIndex(mainTransport,50);mainTransport.VerticalAlignment=VerticalAlignment.Bottom;mainTransport.Height=88;
  WindowStyle=WindowStyle.None;WindowState=WindowState.Maximized;QueueTransportScale();WakeMusicToolbar();UpdateSpectrumLayout();ApplyLyricTypography();prefs.Save();musicIdleTimer.Start();
 }
 void WakeMusicToolbar(){if(!fullscreen)return;musicActivity=DateTime.UtcNow;SetMusicToolbar(true);}
 void SetMusicToolbar(bool visible){
  if(mainTransport==null||musicToolbarVisible==visible)return;musicToolbarVisible=visible;mainTransport.BeginAnimation(UIElement.OpacityProperty,null);
  if(windowRoot!=null)windowRoot.Cursor=visible?System.Windows.Input.Cursors.Arrow:System.Windows.Input.Cursors.None;
  mainTransport.IsHitTestVisible=visible;UpdateSpectrumLayout();
  if(visible){mainTransport.Visibility=Visibility.Visible;mainTransport.Opacity=1;if(EffectsEnabled)mainTransport.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(0,1,TimeSpan.FromMilliseconds(140)));}
  else if(EffectsEnabled){var fade=new DoubleAnimation(1,0,TimeSpan.FromMilliseconds(160));fade.Completed+=(_,_)=>{if(!musicToolbarVisible&&fullscreen)mainTransport.Visibility=Visibility.Collapsed;};mainTransport.BeginAnimation(UIElement.OpacityProperty,fade);}
  else mainTransport.Visibility=Visibility.Collapsed;
 }
 void ExitMusicFullscreen(){
  if(!fullscreen||windowRoot==null||mainTransport==null)return;
  fullscreen=false;musicIdleTimer.Stop();musicToolbarVisible=false;windowRoot.Cursor=System.Windows.Input.Cursors.Arrow;
  mainTransport.BeginAnimation(UIElement.OpacityProperty,null);mainTransport.Visibility=Visibility.Visible;mainTransport.Opacity=1;mainTransport.IsHitTestVisible=true;mainTransport.Height=double.NaN;mainTransport.VerticalAlignment=VerticalAlignment.Stretch;
  Grid.SetRow(mainTransport,2);Panel.SetZIndex(mainTransport,0);sideCol.Width=musicPriorSide;windowRoot.RowDefinitions[0].Height=new GridLength(54);windowRoot.RowDefinitions[2].Height=new GridLength(98);windowRoot.RowDefinitions[3].Height=new GridLength(18);
  WindowStyle=musicPriorStyle;WindowState=musicPriorState;QueueTransportScale();UpdateSpectrumLayout();ApplyLyricTypography();
 }
 internal static string FormatMediaTime(long ms){var t=TimeSpan.FromMilliseconds(Math.Max(0,ms));return t.TotalHours>=1?$"{(int)t.TotalHours}:{t.Minutes:D2}:{t.Seconds:D2}":$"{t.Minutes:D2}:{t.Seconds:D2}";}
 static string Time(long ms)=>FormatMediaTime(ms);
 void Refresh(){_=WriteIdleMusicTags();SampleDebug();UpdateCoverBackdrop();UpdateQuickControls();SyncTvDisplay();miniTitle.Text=current==null?I18n.T("Ready to play."):headline.Text;miniArtist.Text=artistLabel.Text;miniCover.Source=cover.Source;coverFallback.Visibility=cover.Source==null?Visibility.Visible:Visibility.Collapsed;UpdateSleepAndPower();UpdateTransportGlyphs();var playingIcon=SlideshowActive?"stop":player.IsPlaying?"pause":"play";if(!Equals(transportPlay.Tag,playingIcon)){transportPlay.Tag=playingIcon;transportPlay.Content=Glyph(playingIcon,accentInk,21);}if(current==null)return;if(PollCast())return;if(castPosition is double cp&&player.IsPlaying&&player.IsSeekable&&player.Length>0){castPosition=null;if(cp<player.Length/1000.0-.5)player.Time=(long)(cp*1000);}var actualClock=player.Time/1000.0;var vlcState=player.State;var running=player.IsPlaying;if(vlcState==VLCState.Error&&SkipMissingLocal(current))return;if(vlcState==VLCState.Playing||vlcState==VLCState.Paused)ApplySubtitleTiming();
  if(running){observedPlayback=true;if(actualClock>0)lastPlayingPosition=actualClock;if(player.Length>0)lastPlayingLength=player.Length/1000.0;}
  if(actualClock>0&&Math.Abs(actualClock-audioClockPosition)>.035){audioClockPosition=actualClock;audioClockChanged=DateTime.UtcNow;}
  bool terminal=!running&&observedPlayback&&(vlcState==VLCState.Ended||(vlcState==VLCState.Stopped&&Library.NearEnd(lastPlayingPosition,lastPlayingLength)));
  bool localMediaEOF=(current.Kind=="Music"||current.Kind=="Videos")&&current.Uri.IsFile&&castName.Length==0&&!startupPausePending&&Library.AudioEndFallback(observedPlayback,endHandled,userPausedPlayback,pendingSeek!=null||pendingResume!=null||DateTime.UtcNow<audioSeekUntil,vlcState is VLCState.Buffering or VLCState.Opening or VLCState.Error,running,audioClockPosition,lastPlayingLength,(DateTime.UtcNow-audioClockChanged).TotalSeconds);
  if(!endHandled&&!userPausedPlayback&&!startupPausePending&&(terminal||localMediaEOF)){DebugEvent("EOF detected "+(terminal?"terminal-state":"stalled-local-clock")+" time="+audioClockPosition+" length="+lastPlayingLength);HandlePlaybackEnd();return;}if(player.IsPlaying&&current.Kind=="Videos"&&current.Uri.IsFile&&!autoSubtitleAttempted){autoSubtitleAttempted=true;var sub=rotationSubtitle!=null&&File.Exists(rotationSubtitle)?rotationSubtitle:Library.Sidecars(current.Uri,".srt",".ass",".ssa",".vtt",".sub").FirstOrDefault();rotationSubtitle=null;if(sub!=null)Attach(sub);if(prefs.AutoFindSubtitles&&prefs.Online)_=FindSubtitles(current,"",prefs.Language);}
  if(pendingResume is double position&&player.IsPlaying&&player.IsSeekable&&player.Length>0){pendingResume=null;if(double.IsFinite(position)&&position>0&&position<player.Length/1000.0-.5)CommitSeek(position);}
  if(startupPausePending){
   if(startupPauseIssued&&player.State==VLCState.Paused){startupPausePending=false;startupPauseIssued=false;ApplyVolume();SaveSession();}
   else if(!startupPauseIssued&&player.IsPlaying&&pendingResume==null&&pendingSeek==null&&(current.Kind=="Music"||player.VoutCount>0)){startupPauseIssued=true;userPausedPlayback=true;player.SetPause(true);}
   else if(player.State is VLCState.Error or VLCState.Ended){startupPausePending=false;startupPauseIssued=false;userPausedPlayback=true;ApplyVolume();}
  }
  if(player.IsPlaying&&!startupPausePending&&pendingResume==null&&(DateTime.UtcNow-lastSaved).TotalSeconds>=2){lastSaved=DateTime.UtcNow;SaveProgress();}var actual=player.Time/1000.0;if(pausedMusicSeek is double paused){if(player.IsPlaying&&!userPausedPlayback&&!startupPausePending&&player.IsSeekable){pausedMusicSeek=null;pendingSeek=paused;seekUntil=DateTime.UtcNow.AddSeconds(2);if(Math.Abs(actual-paused)>.15)player.Time=(long)(paused*1000);}}else if(pendingSeek is double target&&fadePhase!=1&&(Math.Abs(actual-target)<(current.Kind=="Music" ? .15 : .6)||DateTime.UtcNow>=seekUntil))pendingSeek=null;var shown=pausedMusicSeek??pendingSeek??actual;if(videoFocus&&fullscreenVisible){fullscreenUpdating=true;fullscreenSeek.IsEnabled=player.IsSeekable&&player.Length>0;if(!fullscreenSeek.IsMouseCaptureWithin)fullscreenSeek.Value=player.Length>0?Math.Clamp(shown/(player.Length/1000.0),0,1):0;fullscreenUpdating=false;fullscreenClock.Text=Time((long)(shown*1000))+" / "+Time(player.Length);fullscreenTitle.Text=current.Name;var fullGlyph=player.IsPlaying?"pause":"play";if(!Equals(fullscreenPlay.Tag,fullGlyph)){fullscreenPlay.Tag=fullGlyph;fullscreenPlay.Content=Glyph(fullGlyph,Brushes.White,20);}}if(pipPlayButton!=null){var pipGlyph=player.IsPlaying?"pause":"play";if(!Equals(pipPlayButton.Tag,pipGlyph)){pipPlayButton.Tag=pipGlyph;pipPlayButton.Content=Glyph(pipGlyph);}}updating=true;seek.Value=player.Length>0?Math.Clamp(shown/(player.Length/1000.0),0,1):0;updating=false;if(elapsedClock!=null)elapsedClock.Text=Time((long)(shown*1000));time.Text="−"+Time(Math.Max(0,player.Length-(long)(shown*1000)));int index=lyrics.FindLastIndex(x=>x.Seconds<=shown+lyricOffset);if(index!=lastLyric){lastLyric=index;lyricList.SelectedIndex=index;if(index>=0)AnimateLyric(index);}if(castName.Length>0)status.Text=castName+" · "+castStatus;else if(player.IsPlaying)status.Text=I18n.T("Playing · libVLC · ")+current.Name;else if(player.State==VLCState.Error)status.Text=I18n.T("Playback error");
  if(Environment.GetEnvironmentVariable("MEDIA_SMOKE_REPORT") is string smokeReport&&!File.Exists(smokeReport)&&(DateTime.UtcNow-smokeLastTrace).TotalSeconds>=1){
   smokeLastTrace=DateTime.UtcNow;Console.WriteLine(JsonSerializer.Serialize(new{kind=current.Kind,state=vlcState.ToString(),running,time=player.Time,length=player.Length,outputs=player.VoutCount,seekable=player.IsSeekable,localSubtitleLoaded,lyrics=lyrics.Count,smokeSeekBefore,completedSeekFades,seekGain,fadePhase,videoVisible=video.IsVisible,videoWidth=video.ActualWidth,videoHeight=video.ActualHeight,volume=volume.Value}));
  }
  if(Environment.GetEnvironmentVariable("CI")=="true"&&Environment.GetEnvironmentVariable("MEDIA_SMOKE_REPORT") is string report&&player.IsPlaying&&player.Time>200&&player.VoutCount>0&&!File.Exists(report)){
   if(smokeSeekBefore==null){if(localSubtitleLoaded&&lyrics.Count==0&&player.IsSeekable){smokeSeekBefore=player.Time;SeekTo(12);}}
   else if(smokeSeekBefore<8000&&player.Time>=11500&&player.Time<16000&&completedSeekFades>0&&seekGain==1){var temporary=report+".tmp";File.WriteAllText(temporary,JsonSerializer.Serialize(new{engine="libVLC",playing=true,elapsed=player.Time,videoOutput=player.VoutCount,videoSeekBefore=smokeSeekBefore,videoSeekTarget=12000,videoSeekActual=player.Time,localSubtitleLoaded,videoLyricsEmpty=lyrics.Count==0,seekFadeCompleted=true,seekFadeOutMs=SeekFadeOutMs,seekFadeInMs=SeekFadeInMs}));File.Move(temporary,report,true);SmokeTrace("video report published");}
  }
 }
 static BitmapImage Bitmap(byte[] bytes){using var stream=new MemoryStream(bytes);var b=new BitmapImage();b.BeginInit();b.CacheOption=BitmapCacheOption.OnLoad;b.DecodePixelWidth=1280;b.StreamSource=stream;b.EndInit();b.Freeze();return b;}
 static T? Descendant<T>(DependencyObject parent) where T:DependencyObject{
  for(int i=0;i<VisualTreeHelper.GetChildrenCount(parent);i++){
   var child=VisualTreeHelper.GetChild(parent,i);
   if(child is T found)return found;
   if(Descendant<T>(child) is T nested)return nested;
  }
  return null;
 }
 EventHandler? lyricScrollFrame;
 void CancelLyricScroll(){if(lyricScrollFrame!=null){CompositionTarget.Rendering-=lyricScrollFrame;lyricScrollFrame=null;}}
 void AnimateLyric(int index){
  CancelLyricScroll();
  lyricSmoothScroll?.StopAnimation();
  if(lyricList.ItemContainerGenerator.ContainerFromIndex(index) is not ListBoxItem item||Descendant<ScrollViewer>(lyricList) is not ScrollViewer view){lyricList.ScrollIntoView(lyricList.SelectedItem);return;}
  var from=view.VerticalOffset;var to=Math.Clamp(from+item.TranslatePoint(new Point(0,0),view).Y-(view.ViewportHeight-item.ActualHeight)/2,0,view.ScrollableHeight);
  if(!EffectsEnabled||Math.Abs(to-from)<1){view.ScrollToVerticalOffset(to);return;}
  var start=Stopwatch.GetTimestamp();
  lyricScrollFrame=(_,_)=>{var p=Math.Clamp(Stopwatch.GetElapsedTime(start).TotalMilliseconds/620,0,1);view.ScrollToVerticalOffset(from+(to-from)*(1-Math.Pow(1-p,3)));if(p>=1)CancelLyricScroll();};
  CompositionTarget.Rendering+=lyricScrollFrame;
 }
 void SeedFullscreenLyricTypography(){
  prefs.FullscreenLyricFontSize??=prefs.LyricFontSize;
  prefs.FullscreenLyricLineSpacing??=prefs.LyricLineSpacing;
 }
 double ActiveLyricFontSize=>Math.Clamp(fullscreen?(prefs.FullscreenLyricFontSize??prefs.LyricFontSize):prefs.LyricFontSize,12,100);
 double ActiveLyricLineSpacing=>Math.Clamp(fullscreen?(prefs.FullscreenLyricLineSpacing??prefs.LyricLineSpacing):prefs.LyricLineSpacing,0,50);
 void SetActiveLyricTypography(double size,double spacing){
  SeedFullscreenLyricTypography();
  if(fullscreen){prefs.FullscreenLyricFontSize=size;prefs.FullscreenLyricLineSpacing=spacing;}
  else{prefs.LyricFontSize=size;prefs.LyricLineSpacing=spacing;}
 }
 FontFamily LyricFontFamily()=>new FontFamily(prefs.LyricFontFamily switch{"serif"=>"Georgia","rounded"=>"Segoe UI","mono"=>"Consolas",_=>"Segoe UI"});
 void StyleLyricText(TextBlock text){text.FontFamily=LyricFontFamily();text.FontSize=ActiveLyricFontSize;text.FontWeight=prefs.LyricBold?FontWeights.Bold:FontWeights.Medium;text.LineHeight=text.FontSize*1.25+ActiveLyricLineSpacing;text.LineStackingStrategy=LineStackingStrategy.BlockLineHeight;text.TextAlignment=prefs.LyricCentered?TextAlignment.Center:TextAlignment.Left;text.TextWrapping=TextWrapping.Wrap;}
 void ApplyLyricTypography(){CancelLyricScroll();foreach(var item in lyricList.Items.OfType<ListBoxItem>()){if(item.Content is TextBlock text)StyleLyricText(text);if(item.Tag is int)item.Padding=new Thickness(12,5+ActiveLyricLineSpacing*2/3,12,5+ActiveLyricLineSpacing*2/3);}if(lastLyric>=0&&lastLyric<lyricList.Items.Count)lyricList.ScrollIntoView(lyricList.Items[lastLyric]);}
 void ShowLyricTypography(){
  var pane=new StackPanel{Width=340};
  var family=new ComboBox{ItemsSource=new[]{("system","System font"),("serif","Serif font"),("rounded","Rounded font"),("mono","Monospaced font")}.Select(x=>new KeyValuePair<string,string>(x.Item1,I18n.T(x.Item2))),DisplayMemberPath="Value",SelectedValuePath="Key",SelectedValue=prefs.LyricFontFamily};
  var size=new Slider{Minimum=12,Maximum=100,Value=ActiveLyricFontSize,TickFrequency=1,IsSnapToTickEnabled=true};
  var spacing=new Slider{Minimum=0,Maximum=50,Value=ActiveLyricLineSpacing,TickFrequency=1,IsSnapToTickEnabled=true};
  var bold=new CheckBox{Content=I18n.T("Bold lyrics"),IsChecked=prefs.LyricBold,Foreground=ink};var center=new CheckBox{Content=I18n.T("Center lyrics"),IsChecked=prefs.LyricCentered,Foreground=ink};
  var preview=new TextBlock{Text=I18n.T("Lyrics preview")+"\n"+I18n.T("Lyrics preview"),Margin=new Thickness(0,12,0,12)};
  var sizeLabel=new TextBlock();var spacingLabel=new TextBlock();
  void Update(){prefs.LyricFontFamily=family.SelectedValue as string??"system";SetActiveLyricTypography(size.Value,spacing.Value);prefs.LyricBold=bold.IsChecked==true;prefs.LyricCentered=center.IsChecked==true;sizeLabel.Text=I18n.T("Font size")+" · "+size.Value.ToString("0");spacingLabel.Text=I18n.T("Line spacing")+" · "+spacing.Value.ToString("0");StyleLyricText(preview);ApplyLyricTypography();}
  pane.Children.Add(new TextBlock{Text=I18n.T("Font style")});pane.Children.Add(family);pane.Children.Add(sizeLabel);pane.Children.Add(size);pane.Children.Add(spacingLabel);pane.Children.Add(spacing);pane.Children.Add(bold);pane.Children.Add(center);pane.Children.Add(new ScrollViewer{Content=preview,MaxHeight=210,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled});
  family.SelectionChanged+=(_,_)=>Update();size.ValueChanged+=(_,_)=>Update();spacing.ValueChanged+=(_,_)=>Update();bold.Checked+=(_,_)=>Update();bold.Unchecked+=(_,_)=>Update();center.Checked+=(_,_)=>Update();center.Unchecked+=(_,_)=>Update();
  pane.Children.Add(B("Reset typography",()=>{family.SelectedValue="system";size.Value=16;spacing.Value=9;bold.IsChecked=false;center.IsChecked=false;Update();}));Update();Dialog("Lyrics typography",pane);prefs.Save();
 }
 void SetLyrics(List<Lyric> lines,string plain=""){CancelLyricScroll();lyrics=lines;plainLyrics=plain;lastLyric=-1;lyricList.Items.Clear();for(int i=0;i<lines.Count;i++){var line=lines[i];lyricList.Items.Add(new ListBoxItem{Content=new TextBlock{Text=line.Text,FontSize=15,TextWrapping=TextWrapping.Wrap},Tag=i,Padding=new Thickness(12,10,12,10),MinHeight=42,HorizontalContentAlignment=HorizontalAlignment.Stretch,ToolTip=I18n.T("Seek to lyric")});}if(lines.Count==0&&plain.Length>0)lyricList.Items.Add(new ListBoxItem{Content=new TextBlock{Text=plain,FontSize=16,FontWeight=FontWeights.Medium,LineHeight=29,LineStackingStrategy=LineStackingStrategy.BlockLineHeight,TextWrapping=TextWrapping.Wrap},Padding=new Thickness(8,12,8,12),HorizontalContentAlignment=HorizontalAlignment.Stretch,Focusable=false});ApplyLyricTypography();UpdateLyricsEmpty();}
 void UpdateLyricsEmpty(){bool emptyState=lyrics.Count==0&&plainLyrics.Length==0;if(lyricEmpty.Parent is FrameworkElement emptyPanel)emptyPanel.Visibility=emptyState?Visibility.Visible:Visibility.Collapsed;lyricList.Visibility=emptyState?Visibility.Collapsed:Visibility.Visible;}
 void SeekLyric(int index){if(index<0||index>=lyrics.Count||!player.IsSeekable||player.Length<=0)return;SeekTo(lyrics[index].Seconds-lyricOffset);}
 DispatcherTimer? trackTimer;double trackGain=1,trackFrom=1;int trackPhase;long trackStarted;Entry? pendingTrack;
 void InitSystemVolume(){try{var dev=new NAudio.CoreAudioApi.MMDeviceEnumerator().GetDefaultAudioEndpoint(NAudio.CoreAudioApi.DataFlow.Render,NAudio.CoreAudioApi.Role.Multimedia);sysAudioDevice=dev;sysAudioMuted=dev.AudioEndpointVolume.Mute;double initial=Math.Clamp(Math.Round(dev.AudioEndpointVolume.MasterVolumeLevelScalar*100),0,100);if(initial>0)lastUnmutedVolume=initial;syncingSystemVolume=true;try{volume.Value=initial;}finally{syncingSystemVolume=false;}dev.AudioEndpointVolume.OnVolumeNotification+=OnSystemVolumeNotification;ApplyVolume();}catch{sysAudioDevice=null;}} void OnSystemVolumeNotification(NAudio.CoreAudioApi.AudioVolumeNotificationData data){if(closing)return;Dispatcher.BeginInvoke(()=>{if(closing)return;syncingSystemVolume=true;try{double next=Math.Clamp(Math.Round(data.MasterVolume*100),0,100);sysAudioMuted=data.Muted;if(next>0)lastUnmutedVolume=next;if(Math.Abs(volume.Value-next)>0.5)volume.Value=next;ApplyVolume();}finally{syncingSystemVolume=false;}});} void DisposeSystemVolume(){var dev=sysAudioDevice;sysAudioDevice=null;if(dev==null)return;try{dev.AudioEndpointVolume.OnVolumeNotification-=OnSystemVolumeNotification;}catch{}try{dev.Dispose();}catch{}} void ToggleMute(){if(sysAudioDevice!=null){sysAudioMuted=!sysAudioMuted;try{sysAudioDevice.AudioEndpointVolume.Mute=sysAudioMuted;}catch{}if(!sysAudioMuted&&volume.Value<=0)volume.Value=Math.Clamp(lastUnmutedVolume>0?lastUnmutedVolume:80,1,100);ApplyVolume();}else{if(volume.Value>0){lastUnmutedVolume=volume.Value;sysAudioMuted=true;volume.Value=0;}else{sysAudioMuted=false;volume.Value=Math.Clamp(lastUnmutedVolume>0?lastUnmutedVolume:80,1,100);}try{player.Mute=sysAudioMuted;}catch{}}UpdateTransportGlyphs();} void ApplyVolume(){double clamped=Math.Clamp(volume.Value,0,100);if(clamped>0)lastUnmutedVolume=clamped;if(sysAudioDevice!=null){if(!syncingSystemVolume){try{sysAudioDevice.AudioEndpointVolume.MasterVolumeLevelScalar=(float)(clamped/100.0);sysAudioDevice.AudioEndpointVolume.Mute=sysAudioMuted;}catch{}}int target=startupPausePending?0:(int)Math.Round(100*seekGain*trackGain);if(player.Volume!=target)player.Volume=target;if(backgroundPlayer!=null&&backgroundPlayer.Volume!=100)backgroundPlayer.Volume=100;}else{int target=startupPausePending?0:(int)Math.Round(clamped*seekGain*trackGain);if(player.Volume!=target)player.Volume=target;if(backgroundPlayer!=null&&backgroundPlayer.Volume!=(int)clamped)backgroundPlayer.Volume=(int)clamped;}UpdateTransportGlyphs();}
 void CancelTrackTransition(){trackTimer?.Stop();trackTimer=null;trackPhase=0;pendingTrack=null;trackGain=1;ApplyVolume();}
 void TransitionTrack(Entry item){if(prefs.DisableEffects||current?.Kind!="Music"||item.Kind!="Music"||volume.Value<=0||(!player.IsPlaying&&trackPhase==0)){Play(item);return;}CancelSeekFade();pendingTrack=item;trackFrom=trackGain;trackPhase=1;trackStarted=Stopwatch.GetTimestamp();if(trackTimer==null){trackTimer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(20)};trackTimer.Tick+=(_,_)=>TickTrack();trackTimer.Start();}}
 void TickTrack(){double ms=Stopwatch.GetElapsedTime(trackStarted).TotalMilliseconds;switch(trackPhase){case 1:{double p=Math.Clamp(ms/220,0,1);trackGain=trackFrom*(1-p*p*(3-2*p));ApplyVolume();if(p>=1&&pendingTrack is Entry item){pendingTrack=null;trackPhase=2;trackStarted=Stopwatch.GetTimestamp();PlayNow(item);ApplyVolume();}break;}case 2:if(player.IsPlaying){trackPhase=3;trackStarted=Stopwatch.GetTimestamp();}else if(ms>4000)CancelTrackTransition();break;case 3:{double p=Math.Clamp(ms/320,0,1);trackGain=p*p*(3-2*p);ApplyVolume();if(p>=1)CancelTrackTransition();break;}default:CancelTrackTransition();break;}}
 void CancelSeekFade(){seekFadeTimer?.Stop();seekFadeTimer=null;fadeRequested=null;fadePhase=0;seekGain=1;ApplyVolume();}
 void CommitSeek(double target){if(!player.IsSeekable||player.Length<=0)return;pendingSeek=target;seekUntil=DateTime.UtcNow.AddSeconds(2);pausedMusicSeek=current?.Kind=="Music"&&!player.IsPlaying?target:null;player.Time=(long)(target*1000);if(!startupPausePending)SaveSession();}
 void TickSeekFade(){
  if(fadeRequested is not double target||!player.IsSeekable||player.Length<=0){CancelSeekFade();return;}
  double ms=Stopwatch.GetElapsedTime(fadeStart).TotalMilliseconds;
  switch(fadePhase){
   case 1:{double p=Math.Clamp(ms/SeekFadeOutMs,0,1);seekGain=fadeStartGain*(1-p*p*(3-2*p));ApplyVolume();if(p>=1){CommitSeek(target);fadePhase=2;fadeStart=Stopwatch.GetTimestamp();}break;}
   case 2:if(Math.Abs(player.Time/1000.0-target)<.7||ms>=400||!player.IsPlaying){fadePhase=3;fadeStart=Stopwatch.GetTimestamp();}break;
   case 3:{double p=Math.Clamp(ms/SeekFadeInMs,0,1);seekGain=p*p*(3-2*p);ApplyVolume();if(p>=1){completedSeekFades++;CancelSeekFade();}break;}
   default:CancelSeekFade();break;
  }
 }
 void SeekTo(double seconds){if(!player.IsSeekable||player.Length<=0||!double.IsFinite(seconds))return;var target=Math.Clamp(seconds,0,player.Length/1000.0);audioSeekUntil=DateTime.UtcNow.AddSeconds(2);audioClockPosition=target;audioClockChanged=DateTime.UtcNow;pendingSeek=target;seekUntil=DateTime.UtcNow.AddSeconds(2);updating=true;seek.Value=target/(player.Length/1000.0);updating=false;
  if(prefs.DisableEffects||current?.Kind=="Music"||!player.IsPlaying||volume.Value<=0){CancelTrackTransition();CancelSeekFade();CommitSeek(target);return;}fadeRequested=target;if(fadePhase!=1){fadePhase=1;fadeStart=Stopwatch.GetTimestamp();fadeStartGain=seekGain;}
  if(seekFadeTimer==null){seekFadeTimer=new DispatcherTimer(DispatcherPriority.Normal){Interval=TimeSpan.FromMilliseconds(20)};seekFadeTimer.Tick+=(_,_)=>TickSeekFade();seekFadeTimer.Start();}
 }
 async Task Enrich(Entry e,bool manual=false){if(!e.Uri.IsFile||!new[]{"Music","Videos"}.Contains(e.Kind))return;enrichment=new();var token=enrichment.Token;string title=Library.TitleYear(e.Uri).Title,artist="",album="";double trackDuration=0;try{using var tag=TagLib.File.Create(e.Uri.LocalPath);title=tag.Tag.Title??title;artist=string.Join(", ",tag.Tag.Performers);album=tag.Tag.Album??"";trackDuration=tag.Properties.Duration.TotalSeconds;if(tag.Tag.Pictures.Length>0&&!(e.Kind=="Music"&&SongArtwork.HasManual(e.Location)))cover.Source=Bitmap(tag.Tag.Pictures[0].Data.Data);}catch{}title=LyricsLookup.Repair(title);artist=LyricsLookup.Repair(artist);album=LyricsLookup.Repair(album);if(SavedSong(e) is string[] edited&&edited.Length==2){title=edited[0];artist=edited[1];}headline.Text=title;artistLabel.Text=artist;try{if(cover.Source==null){var dir=Path.GetDirectoryName(e.Uri.LocalPath)!;foreach(var path in Library.Sidecars(e.Uri,".jpg",".png",".jpeg").Concat(new[]{"cover.jpg","folder.jpg","poster.jpg"}.Select(x=>Path.Combine(dir,x))))if(File.Exists(path)){cover.Source=Bitmap(File.ReadAllBytes(path));break;}}
   if(e.Kind=="Music"){var local=Library.Sidecars(e.Uri,".lrc").FirstOrDefault();if(prefs.SelectedLyrics.TryGetValue(e.Location,out var chosenLyric))ApplySelectedLyrics(chosenLyric);else if(!manual&&local!=null)SetLyrics(Library.Lrc(File.ReadAllText(local)));else if(!manual&&prefs.AutomaticLyrics.TryGetValue(e.Location,out var cachedLyric))ApplySelectedLyrics(cachedLyric);else if(!manual){var embedded=await Task.Run(()=>{try{using var tag=TagLib.File.Create(e.Uri.LocalPath);return tag.Tag.Lyrics??"";}catch{return "";}},token);if(token.IsCancellationRequested||current?.Location!=e.Location)return;if(!string.IsNullOrWhiteSpace(embedded)){var timedRows=Library.Lrc(embedded);SetLyrics(timedRows,timedRows.Count>0?string.Join("\n",timedRows.Select(x=>x.Text)):embedded);}}if(!prefs.Online)return;
    if(lyrics.Count==0&&plainLyrics.Length==0){try{var match=await LyricsLookup.Find(title,prefs.MetadataOverrides.ContainsKey(e.Location)?title:Path.GetFileNameWithoutExtension(e.Uri.LocalPath),artist,album,trackDuration,token);if(match is JsonElement row&&!token.IsCancellationRequested&&current?.Location==e.Location){if(!prefs.MetadataOverrides.ContainsKey(e.Location)&&LyricsLookup.Canonical(title,e.Name,artist,trackDuration,row) is string[] pair){title=pair[0];artist=pair[1];prefs.ResolvedSongs[e.Location]=pair;prefs.Save();headline.Text=title;artistLabel.Text=artist;UpdateVisibleSong(e);}
     var synced=Library.Lrc(row.Text("syncedLyrics"));var plain=row.Text("plainLyrics");var actual=LyricsLookup.Duration(row);var ts=LyricsLookup.TitleSimilarity(LyricsLookup.Titles(title,e.Name,artist),row.Text("trackName"));var ars=LyricsLookup.ArtistSimilarity(artist,row.Text("artistName"));bool timed=synced.Count>0&&LyricsLookup.DurationCompatible(trackDuration,actual,ts,ars);if(!prefs.SelectedLyrics.ContainsKey(e.Location)){if(timed)SetLyrics(synced,plain);else SetLyrics(new(),plain.Length>0?plain:string.Join("\n",synced.Select(x=>x.Text)));if(prefs.AutomaticLyrics.Count>=1000&&!prefs.AutomaticLyrics.ContainsKey(e.Location))prefs.AutomaticLyrics.Remove(prefs.AutomaticLyrics.Keys.First());prefs.AutomaticLyrics[e.Location]=new SelectedLyric(new ManualLyric(row.Text("id"),row.Text("trackName"),row.Text("artistName"),row.Text("albumName"),actual,row.Text("syncedLyrics"),plain),timed);prefs.Save();DebugEvent($"lyrics-match auto title={ts:F2} artist={ars:F2} duration-diff={Math.Abs(trackDuration-actual):F1} timed={timed}");}}}catch when(!token.IsCancellationRequested){}}
    if(cover.Source==null&&!token.IsCancellationRequested){var art=await OnlineCover.Find(title,artist,e.Name,token);if(!token.IsCancellationRequested&&current?.Location==e.Location&&art!=null){cover.Source=art;SongArtwork.Save(e.Location,art);UpdateVisibleSong(e,art);}}
   }else if(prefs.Online&&tmdb.Length>0&&cover.Source==null){var (movie,year)=Library.TitleYear(e.Uri);var q=new List<(string,string)>{("query",movie),("include_adult","false")};if(year!=null)q.Add(("year",year));using var data=await Providers.Json(Providers.Query("https://api.themoviedb.org/3/search/movie",q.ToArray()),token,new(){{"Authorization","Bearer "+tmdb}});var row=data.RootElement.GetProperty("results").EnumerateArray().FirstOrDefault(x=>x.Text("title").Equals(movie,StringComparison.OrdinalIgnoreCase));if(row.ValueKind!=JsonValueKind.Undefined&&row.Text("poster_path").StartsWith('/')){var art=await Providers.Bytes("https://image.tmdb.org/t/p/w500"+row.Text("poster_path"),token);if(!token.IsCancellationRequested)cover.Source=Bitmap(art);}}
  }catch(Exception ex){if(!token.IsCancellationRequested)status.Text=I18n.T("Metadata: ")+ex.Message;}}
 string? themeAuditDialogPath;
 void CaptureAuditDialog(Window w,FrameworkElement visual,string filename){
  w.UpdateLayout();visual.UpdateLayout();int width=(int)Math.Ceiling(visual.ActualWidth),height=(int)Math.Ceiling(visual.ActualHeight);
  if(width<200||height<100)throw new Exception("Dialog layout invalid");
  var bitmap=new RenderTargetBitmap(width,height,96,96,PixelFormats.Pbgra32);bitmap.Render(visual);
  var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));using var output=File.Create(filename);encoder.Save(output);
 }
 bool Dialog(string title,UIElement child){var w=new Window{Title=I18n.T(title),Owner=this,SizeToContent=SizeToContent.WidthAndHeight,MaxHeight=Math.Max(320,SystemParameters.WorkArea.Height-80),WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=surface,Foreground=ink};var dock=new DockPanel{Margin=new Thickness(16),Background=surface};var footer=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};DockPanel.SetDock(footer,Dock.Bottom);var cancel=B("Cancel",()=>w.DialogResult=false);cancel.IsCancel=true;footer.Children.Add(cancel);var ok=B("OK",()=>w.DialogResult=true);ok.Background=accent;ok.Foreground=accentInk;ok.IsDefault=true;footer.Children.Add(ok);dock.Children.Add(footer);var scroller=new ScrollViewer{VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,Content=child,Margin=new Thickness(0,0,0,10)};ThinScroll(scroller);dock.Children.Add(scroller);w.Content=dock;
  Exception? captureError=null;
  if(Environment.GetEnvironmentVariable("CI")=="true"&&themeAuditDialogPath is string capturePath){
   w.ContentRendered+=(_,_)=>{try{CaptureAuditDialog(w,dock,capturePath);}catch(Exception ex){captureError=ex;}finally{w.DialogResult=false;}};
  }
  bool accepted=w.ShowDialog()==true;if(captureError!=null)throw new Exception("Settings visual capture failed",captureError);return accepted;}
 bool IsTemporaryPreview(){
  var path=Environment.ProcessPath??"";
  return path.StartsWith(Path.GetTempPath(),StringComparison.OrdinalIgnoreCase);
 }
 void AskDefault(){
  if(PopupTheme.Show(this,I18n.T("Use Open Media Player as the default for videos, music, photos and M3U playlists? Windows will let you confirm the file types."),I18n.T("Default media player"),MessageBoxButton.YesNo,MessageBoxImage.Question)!=MessageBoxResult.Yes)return;
  if(IsTemporaryPreview()){PopupTheme.Show(this,I18n.T("Move the application to a permanent folder first."));return;}
  try{
   var exe=Environment.ProcessPath??throw new InvalidOperationException("Missing executable");
   const string progId="OpenProjects.OpenMediaPlayer.Media";
   const string capability=@"Software\OpenProjects\OpenMediaPlayer\Capabilities";
   using var classes=Registry.CurrentUser.CreateSubKey(@"Software\Classes\"+progId);
   classes.SetValue("","Open Media Player media");
   using(var cmd=classes.CreateSubKey(@"shell\open\command"))cmd.SetValue("","\""+exe+"\" \"%1\"");
   using(var icon=classes.CreateSubKey("DefaultIcon"))icon.SetValue("",exe+",0");
   using var caps=Registry.CurrentUser.CreateSubKey(capability);
   caps.SetValue("ApplicationName","Open Media Player");
   caps.SetValue("ApplicationDescription","Video, music, photos and IPTV playlists");
   using var assoc=caps.CreateSubKey("FileAssociations");
   assoc.DeleteValue(".iso",false);
    using(var iso=Registry.CurrentUser.OpenSubKey(@"Software\Classes\.iso\OpenWithProgids",true))iso?.DeleteValue(progId,false);
    foreach(var ext in new[]{".mp4",".mkv",".mov",".avi",".webm",".m4v",".ts",".mpeg",".mpg",".wmv",".flv",".vob",".m2ts",".3gp",".ogv",".mp3",".flac",".wav",".aac",".m4a",".ogg",".opus",".aiff",".aif",".wma",".alac",".ape",".mka",".mid",".wv",".tta",".tak",".aifc",".caf",".w64",".dsf",".dff",".thd",".oga",".jpg",".jpeg",".png",".heic",".heif",".gif",".tiff",".tif",".bmp",".webp",".m3u",".m3u8"}){
    assoc.SetValue(ext,progId);
    using var openWith=Registry.CurrentUser.CreateSubKey(@"Software\Classes\"+ext+@"\OpenWithProgids");
    openWith.SetValue(progId,Array.Empty<byte>(),RegistryValueKind.None);
   }
   using(var reg=Registry.CurrentUser.CreateSubKey(@"Software\RegisteredApplications"))reg.SetValue("Open Media Player",capability);
   OpenExternalUrl("ms-settings:defaultapps?registeredAppUser=Open%20Media%20Player",msg=>PopupTheme.Show(this,msg,I18n.T("Default media player")));
  }catch(Exception ex){PopupTheme.Show(this,ex.Message,I18n.T("Default media player"));}
 }
 void ChooseLanguage(){
  var options=I18n.Enabled.Select(code=>new KeyValuePair<string,string>(code,I18n.Languages[code])).ToArray();
  var box=new ComboBox{MinWidth=220,ItemsSource=options,DisplayMemberPath="Value",SelectedValuePath="Key",SelectedValue=I18n.Language};
  if(!Dialog("Interface language",box)||box.SelectedValue is not string code||code==I18n.Language)return;
  prefs.UiLanguage=code;prefs.Save();if(PopupTheme.Show(this,I18n.T("Restart to apply the language?"),I18n.T("Interface language"),MessageBoxButton.YesNo)==MessageBoxResult.Yes){try{Process.Start(new ProcessStartInfo(Environment.ProcessPath!){UseShellExecute=true});Close();}catch(Exception e){status.Text=e.Message;}}
 }
 void EditSong(){if(current!=null)EditSong(current);}
 string CopyMusicFile(Entry item){
  if(item.Kind!="Music"||!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath))return I18n.T("Local music file is unavailable.");
  try{
   var files=new System.Collections.Specialized.StringCollection();
   files.Add(item.Uri.LocalPath);
   Clipboard.SetFileDropList(files);
   return I18n.T("Music file copied. Paste into a chat that supports file attachments.");
  }catch(Exception){return I18n.T("Could not copy music file.");}
 }
 string LyricsPrompt(Entry item,string title,string artist){
  var duration=Time(current?.Location==item.Location?player.Length:0);
  var filename=item.Uri.IsFile?Path.GetFileName(item.Uri.LocalPath):item.Name;
  var prompt=I18n.Language=="vi"?$"""
   # OPEN MEDIA PLAYER — TẠO LRC CHI TIẾT TỪNG CÂU
   
   ## THÔNG TIN BẢN THU
   - Tệp: {filename}
   - Bài hát: {title}
   - Ca sĩ: {artist}
   - Thời lượng metadata: {duration} (đo lại từ âm thanh nếu có).
   - Giữ nguyên ngôn ngữ, lời và thứ tự bản thu.
   
   ## 1. TÌM NHANH, ƯU TIÊN KẾT QUẢ
   Sử dụng công cụ Google Search/Web Search, Browser và API công khai khả dụng ngay trong lượt này. Tìm LRC trên LRCLIB (https://lrclib.net/api/search, https://lrclib.net/api/get), các trang nhạc, lời bài hát và nguồn hợp pháp. Thử tên có dấu/không dấu, ca sĩ, mã tệp và thời lượng. Đối chiếu bản gốc, cover, live, remix, acoustic; kiểm tra mốc đầu/giữa/cuối. Nếu LRC đúng bản thu và đủ chi tiết, xuất ngay. Không kéo dài tìm kiếm khi đã có MP3 và lời đủ dùng.
   Nếu đã có TXT/LRC đính kèm, sử dụng ngay, không yêu cầu tải lại. TXT có thể chỉ chứa một lượt verse/chorus; phải đối chiếu các lượt lặp thực tế, không mặc định lời thiếu là bài kết thúc.
   
   ## 2. PHÂN TÍCH PHỔ NHANH TRƯỚC ASR
   Đọc/giải mã tệp âm thanh thật bằng công cụ có sẵn. Đo thời lượng chính xác đến mili giây. Dùng waveform, STFT/FFT, phổ log/mel, RMS, spectral flux và onset để phát hiện nhịp, phách, khoảng nghỉ và mốc chuyển đoạn. Dùng tự tương quan/beat tracking để ước lượng BPM và lưới nhịp; kiểm tra nửa/gấp đôi tempo, vị trí phách đầu và thay đổi tốc độ.
   - Lập sơ đồ intro, verse, pre-chorus, chorus, rap, bridge, instrumental, outro dựa trên âm thanh, không chia đều toàn bài.
   - Dùng self-similarity, chroma và tương quan chéo đặc trưng phổ theo cửa sổ để tìm các đoạn lặp; đo độ trễ thực tế giữa các lượt. Nếu điệp khúc nâng tông, thử so sánh chroma dịch vòng theo bán âm hoặc đặc trưng ít phụ thuộc cao độ; kiểm tra độ trễ riêng, không áp cứng thời gian lượt đầu.
   - Phóng to phổ ở từng vùng hát (ví dụ cửa sổ 5–15 giây, hop 10–25 ms khi cần) để xác định onset, điểm nghỉ/lấy hơi, độ dài câu và phách vào lời. Đối chiếu độ dài âm tiết và nhịp hát; dùng lưới nhịp làm gợi ý, không ép tất cả câu lên cùng khoảng cách hay phách.
   - Căn từng câu lượt đầu; dùng offset đo được để đề xuất mốc cho các lượt lặp, rồi kiểm tra và chỉnh từng lượt độc lập. Nếu tempo đổi, căn lại cục bộ hoặc dùng DTW. Kiểm tra riêng điệp khúc cuối, câu kéo dài, câu vào sớm và đoạn nâng tông.
   - Không suy ra từ ngữ từ phổ. Nếu lời đã có, dùng cấu trúc câu, nhịp và các mốc phổ làm bằng chứng ước lượng, ghi rõ mức tin cậy. Không dùng số BPM, độ lệch, số lượt lặp hay thời điểm từ bài khác làm mặc định.
   
   ## 3. BẮT BUỘC ƯU TIÊN TIMESTAMP RIÊNG TỪNG CÂU
   Mỗi câu hát là một dòng [mm:ss.xx] lời, bao gồm mọi lần lặp đã đối chiếu. Không gộp hai câu bằng dấu /, không gộp cả verse/chorus khi có thể căn từng câu dựa trên bằng chứng. Căn vào lúc câu bắt đầu, không phải lúc kết thúc. Ưu tiên sai số thấp nhưng không coi hai chữ số thập phân là độ chính xác đã kiểm chứng.
   Chỉ nếu chưa đủ bằng chứng để tách từng câu mới xử lý đoạn khó bằng nghe trực tiếp, ASR hoặc forced alignment. Kiểm tra model/cache thực tế; nếu môi trường cho phép, dùng model nhẹ đáng tin cậy; chỉ tách vocal nếu nhạc nền cản trở. Không bắt người dùng cài đặt, không gửi tệp ra dịch vụ khác khi chưa được phép. Nếu đủ bằng chứng từ phổ, xuất ngay, không chạy ASR/tách vocal thừa. Nếu vẫn không xác định được từng câu, giữ nhóm câu có mốc đáng tin cậy và ghi rõ đoạn chưa chắc; không bịa mốc.
   Bảo toàn lời người dùng gửi, dấu tiếng Việt và đoạn lặp. Không tự dịch/sáng tác. Chỉ bổ sung lời thực sự xác minh được và được phép xuất.
   
   ## 4. KIỂM TRA VÀ XUẤT NGAY
   Kiểm tra timestamp tăng dần, không âm/vượt thời lượng, không thiếu câu/lượt lặp, không trôi mốc đầu–giữa–cuối. Chèn dòng timestamp trống tại khoảng nhạc không lời khi có căn cứ để xóa lời cũ. Chọn mốc credit sau câu cuối và trước hết nhạc, ưu tiên khoảng 5 giây cuối; nếu chưa biết chính xác thì ghi rõ ước lượng. Không che lời cuối.
   Xuất một khối code Copy duy nhất và tệp UTF-8 .lrc có nội dung giống hệt, tên {title} - {artist}.lrc. Có thể thêm [ti:] và [ar:]. Mỗi câu một timestamp. BẮT BUỘC CREDIT: đúng một dòng hiển thị nguyên văn Shared via Open Media Player by trisanghy, không URL, không dùng thẻ [by:] thay thế, không lặp hoặc đặt ngoài khối Copy. Với LRC, đặt credit khoảng 5 giây trước khi hết bản thu, sau khi câu cuối đã hát xong; ngay sau credit thêm đúng một dòng chỉ có timestamp tại thời lượng thực tế trừ 1 giây. Ví dụ bài dài 04:49, lời đã kết thúc: [04:44.00]Shared via Open Media Player by trisanghy, sau đó xuống dòng [04:48.00] (không có chữ). Không dùng mốc ví dụ cho bài khác. Nếu không đủ chỗ, ưu tiên lời hát và không bịa mốc. Với TXT, dòng cuối là Shared via Open Media Player by trisanghy, không timestamp. Không tạo link file giả.
   Báo cáo ngắn sau kết quả: thời lượng đo được, BPM, mốc đoạn hát, offset lặp, nâng tông nếu có bằng chứng, số dòng lời, phương pháp thực tế và phần chưa xác minh. Mức A = từng câu đã xác minh; B = từng câu ước lượng có bằng chứng âm thanh; C = theo đoạn; D = LRC gần khớp chưa xác minh; E = TXT. Không bịa tỷ lệ chính xác. Chỉ tạo biểu đồ khi hữu ích. Ưu tiên trả kết quả sớm, không báo cáo dài dòng.
   
   ## 5. NẾU THIẾU LỜI ĐƯỢC PHÉP XỬ LÝ
   Nếu đã tìm nguồn nhưng không thể xuất toàn bộ lời, đặt mục MỞ TRANG LỜI BÀI HÁT ĐỂ SAO CHÉP ngay đầu câu trả lời. Gửi 1–3 link trực tiếp đã mở kiểm tra (tên website, phiên bản, link Markdown và URL https:// nguyên văn trên dòng riêng); nếu chưa mở được ghi rõ chưa xác minh. Không đoán URL. Nếu không có trang cụ thể, cung cấp Google search URL mã hóa tên bài + ca sĩ + lời bài hát, ghi rõ chỉ là link tìm kiếm. Sau đó mới đề nghị dán lời; không yêu cầu lại MP3 đã có.
   Thực hiện ngay bằng công cụ khả dụng. Không giả lập tìm kiếm, nghe, phân tích hoặc tạo file. Trả kết quả tốt nhất được phép trong lượt này.
   """:$"""
   # OPEN MEDIA PLAYER — DETAILED LINE-BY-LINE LRC
   
   ## TRACK
   - File: {filename}
   - Title: {title}
   - Artist: {artist}
   - Metadata duration: {duration} (measure actual audio if available).
   - Preserve the recording's original language, lyrics and order.
   
   ## 1. SEARCH QUICKLY, PRIORITIZE RESULTS
   Use available Google Search/Web Search, browser and public APIs now. Look for LRC via LRCLIB (https://lrclib.net/api/search, https://lrclib.net/api/get), music and legitimate lyrics sources. Try accented/unaccented titles, artist, file ID and duration. Distinguish original, cover, live, remix and acoustic versions; verify beginning, middle and end anchors. If a detailed LRC matches the recording, deliver it immediately. Do not prolong searching when the supplied audio and lyrics are sufficient.
   Use attached TXT/LRC immediately; never ask for already supplied files. A TXT may contain only one verse/chorus cycle: verify actual repetitions rather than assuming that the last supplied line is the end of the recording.
   
   ## 2. FAST SPECTRAL ANALYSIS BEFORE ASR
   Actually decode the supplied audio with available tools. Measure runtime in milliseconds. Use waveform, STFT/FFT, log/mel spectrum, RMS, spectral flux and onset detection to identify beats, rests and section boundaries. Estimate BPM and beat grid using autocorrelation/beat tracking; check half/double tempo, downbeat phase and tempo changes.
   - Map intro, verse, pre-chorus, chorus, rap, bridge, instrumental and outro from audio evidence; never divide the entire duration evenly.
   - Use self-similarity, chroma and windowed spectral-feature cross-correlation to locate repeated sections and measure their actual time offsets. For key-changed choruses, compare circularly shifted chroma across semitones or pitch-insensitive features; measure their own offsets instead of imposing the first pass's timing.
   - Inspect the detailed spectrum around each vocal region (e.g. 5–15-second windows, 10–25 ms hops when useful) for onsets, rests/breaths, phrase lengths and pickup beats. Cross-check syllable counts and singing rhythm. Use the beat grid as a guide, not a requirement that every line has equal duration or begins on a beat.
   - Align individual lines in the first pass, use measured repeat offsets to propose anchors for later passes, then inspect and refine each independently. For tempo changes use local alignment or DTW. Check the final chorus, held notes, early pickups and key changes separately.
   - A spectrum cannot identify words. Use supplied lyric structure, rhythm and spectral anchors as evidence for estimates, explicitly label uncertainty. Never reuse another song's BPM, offsets, repeat count or timestamps as defaults.
   
   ## 3. REQUIRED: PRIORITIZE ONE TIMESTAMP PER LYRIC LINE
   Output each sung line on its own [mm:ss.xx] line, including every verified repetition. Do not join two lines with / or group entire verses/choruses when evidence supports individual alignment. Anchor the start of the phrase, not its end. Two decimal places are formatting, not proof of verified accuracy.
   Only when spectral evidence is insufficient, use direct audio understanding, ASR or forced alignment for difficult regions. Check actual installed models/cache; use a lightweight trusted model when the environment permits; separate vocals only if accompaniment obstructs recognition. Do not require user installations or send audio to another service without consent. If spectral evidence is sufficient, deliver without unnecessary ASR/separation. If individual lines remain unsupported, keep only evidence-based group anchors and label uncertain sections; never fabricate timings.
   Preserve supplied words, diacritics and repetitions. Do not translate or invent lyrics; only add genuinely verified and permitted content.
   
   ## 4. VALIDATE AND DELIVER NOW
   Check increasing nonnegative timestamps within measured duration, missing lines/repeats and drift across beginning/middle/end. Insert empty timestamp lines at evidenced instrumental breaks to clear stale lyrics. Choose a credit timestamp after the final sung line and before the track ends, preferably within the last five seconds; label an estimated anchor if uncertain. Never obscure the final lyric.
   Deliver one copyable plain code block and an identical UTF-8 .lrc file named {title} - {artist}.lrc. Optional [ti:] and [ar:] metadata. One timestamp per lyric line. REQUIRED CREDIT: exactly one visible line reading Shared via Open Media Player by trisanghy, without a URL; never substitute a [by:] tag, duplicate the credit, or put it outside the copyable block. For LRC, place credit about five seconds before the actual recording ends, after the final sung phrase; immediately after it add exactly one timestamp-only blank line at actual duration minus one second. Example for a 04:49 recording with vocals finished: [04:44.00]Shared via Open Media Player by trisanghy, then on a separate line [04:48.00] with no text. Never reuse example timestamps for other tracks. If there is insufficient room, prioritize the lyrics and never invent timing. For TXT, the last line must read Shared via Open Media Player by trisanghy without a timestamp. Never invent download links.
   Keep the report brief and after the result: measured runtime, BPM, section anchors, repeat offsets, evidenced key changes, lyric line count, actual methods and uncertainty. Quality A = verified line-level; B = evidence-based estimated line-level; C = section-level; D = near-match unverified LRC; E = TXT. No invented accuracy percentages. Charts only when useful. Prioritize usable results over lengthy reporting.
   
   ## 5. IF PERMITTED LYRICS ARE MISSING
   If sources were found but complete lyrics cannot be output, put OPEN LYRICS TO COPY at the beginning of the response. Provide 1–3 actual direct pages checked when possible (website, version, clickable Markdown link and literal https:// URL on its own line); mark unopened pages unverified. Never guess URLs. If no page is found, give an encoded Google search URL for title + artist + lyrics and identify it as a search link only. Then request pasted lyrics; never request audio already attached.
   Execute now with available tools. Never simulate search, listening, analysis or file creation. Return the best permitted result in this turn.
   """;
  return prompt;
 }
 void CopyLyricsPrompt(Entry item,string title,string artist){
  try{Clipboard.SetText(LyricsPrompt(item,title,artist));status.Text=I18n.T("Prompt copied");}catch(Exception ex){status.Text=ex.Message;}
 }
 string CopyLyricsPackage(Entry item,string title,string artist,string importedText){
  if(item.Kind!="Music"||!item.Uri.IsFile||!File.Exists(item.Uri.LocalPath))return I18n.T("Local music file is unavailable.");
  try{
   string prompt=LyricsPrompt(item,title,artist);
   var root=Path.Combine(Path.GetTempPath(),"OpenMediaPlayer-LyricsClipboard");Directory.CreateDirectory(root);
   foreach(var old in Directory.EnumerateDirectories(root)){try{if(Directory.GetCreationTimeUtc(old)<DateTime.UtcNow.AddDays(-7))Directory.Delete(old,true);}catch{}}
   var folder=Path.Combine(root,Guid.NewGuid().ToString("N"));Directory.CreateDirectory(folder);
   var promptFile=Path.Combine(folder,"AI-prompt.txt");File.WriteAllText(promptFile,prompt,new UTF8Encoding(false));
   var files=new System.Collections.Specialized.StringCollection();files.Add(promptFile);files.Add(item.Uri.LocalPath);
   files.AddRange(Library.Sidecars(item.Uri,".txt",".srt",".lrc").Where(File.Exists).ToArray());
   string plain="",synced="";
   if(!string.IsNullOrWhiteSpace(importedText)&&ParseImportedLyrics(importedText,title,artist,current?.Location==item.Location?player.Length/1000.0:0) is ManualLyric imported){
    plain=Library.ExportLyrics(Library.Lrc(imported.Synced),imported.DisplayText,false);
    synced=imported.Synced;
   }else if(current?.Location==item.Location){
    plain=Library.ExportLyrics(lyrics,plainLyrics,false);
    synced=Library.ExportLyrics(lyrics,plainLyrics,true,lyricOffset);
   }
   var stem=Path.GetFileNameWithoutExtension(item.Uri.LocalPath);
   if(!string.IsNullOrWhiteSpace(plain)){var path=Path.Combine(folder,stem+".current-lyrics.txt");File.WriteAllText(path,plain,new UTF8Encoding(false));files.Add(path);}
   if(!string.IsNullOrWhiteSpace(synced)){var path=Path.Combine(folder,stem+".current-lyrics.lrc");File.WriteAllText(path,synced,new UTF8Encoding(false));files.Add(path);}
   int lyricCount=files.Count-2;
   var data=new DataObject();data.SetText(prompt,TextDataFormat.UnicodeText);data.SetFileDropList(files);Clipboard.SetDataObject(data,true);
   return I18n.T(lyricCount>0?"Prompt, music and lyrics copied.":"Prompt and music copied; no lyrics available.");
  }catch(Exception ex){return I18n.T("Could not copy lyrics package.")+" "+ex.Message;}
 }
 void CopySubtitlePrompt(Entry item,string language){
  var duration=Time(current?.Location==item.Location?player.Length:0);
  var prompt=I18n.Language=="vi"?$"Hãy chủ động tìm kiếm trên Internet để tìm phụ đề SRT đồng bộ cho Open Media Player.\nTệp: {item.Name}\nThời lượng: {duration}\nNgôn ngữ phụ đề: {language}\n1. Tìm phụ đề từ nhiều nguồn hợp pháp, thử tên tệp, tên phim/video, năm, tập, phiên bản và ngôn ngữ; kiểm tra API công khai nếu có.\n2. Đối chiếu thời lượng, phiên bản phát hành, tập và ngôn ngữ. Có thể đưa phụ đề bản khác làm phương án dự phòng, ghi rõ khác biệt và cảnh báo chưa xác minh độ đồng bộ.\n3. Nếu chưa có SRT phù hợp, tìm nguồn video hợp pháp, báo URL và thời lượng. Chỉ phân tích khi thực sự truy cập được và được phép.\n4. Chỉ khi không có kết quả trực tuyến hữu ích mới yêu cầu tải tệp gốc lên và kiểm tra khả năng phân tích. Với nội dung được phép, chép lời thoại thực tế và dịch nếu cần.\n5. Kiểm tra số thứ tự, HH:MM:SS,mmm --> HH:MM:SS,mmm, nội dung và dòng trống; mốc tăng dần, không chồng lấn hoặc vượt thời lượng. Không bịa lời hay thời gian hoặc tuyên bố đã kiểm tra khi chưa phân tích.\n6. Luôn xếp kết quả từ tốt nhất đến tương đối: SRT đúng bản và ngôn ngữ, SRT gần khớp có cảnh báo, phụ đề VTT/ASS hoặc TXT lời thoại nếu có. Ưu tiên hiển thị SRT hoặc TXT thuần trong khối mã sao chép được trong chat khi được phép; có thể kèm tệp UTF-8. Nếu không thể hiển thị, cung cấp URL trực tiếp đã kiểm tra tới nguồn để người dùng mở và sao chép hoặc tải. Ghi rõ phiên bản, thời lượng, ngôn ngữ và mức độ khớp; không gửi link hỏng.\nCập nhật tiến trình thực tế bằng tiếng Việt theo từng bước: tên nguồn, URL, kết quả, trạng thái kiểm tra, lý do thất bại; tự chuyển nguồn. Không giả lập tiến trình. Vẫn trả về phương án gần đúng hoặc TXT nếu có; chỉ yêu cầu tệp gốc khi không có kết quả hữu ích. Bắt đầu tìm kiếm ngay.":$"Proactively search the Internet for synchronized SRT subtitles for Open Media Player.\nFile: {item.Name}\nDuration: {duration}\nSubtitle language: {language}\n1. Search several legitimate subtitle sources and public APIs when available, using filename, title, year, episode, release and language variants.\n2. Verify runtime, release, episode and language. List alternate releases as fallback candidates only, with clear differences and synchronization warnings.\n3. If no matching SRT exists, find legitimate video sources, report URLs and runtime, and analyze only if actually accessible and permitted.\n4. Only if no useful online result exists, request the original file and verify analysis capability. For permitted content, transcribe actual speech and translate if required.\n5. Validate numbered cues, HH:MM:SS,mmm --> HH:MM:SS,mmm, text and blank lines; chronological nonoverlapping timing within runtime. Never invent dialogue or timings or claim unperformed checks.\n6. Rank useful results best to approximate: exact-release SRT in the requested language, near-match SRT with warnings, VTT/ASS subtitles or TXT transcript if available. When permitted, show plain SRT or TXT directly in a copyable chat code block; optionally attach a UTF-8 file. Otherwise supply verified direct source URLs for manual copying or downloading. Label release, runtime, language and match quality; do not send broken links.\nReport real progress in English at every step with source, URL, results, verification status and failure reasons. Continue to other sources; never simulate searches or analysis. Still return near-match or TXT alternatives when available; request the original file only if no useful result exists. Begin searching now.";
  try{Clipboard.SetText(prompt);status.Text=I18n.T("Prompt copied");}catch(Exception ex){status.Text=ex.Message;}
 }
 internal static ManualLyric? ParseImportedLyrics(string input,string title,string artist,double duration){
  var value=input.Replace("\r\n","\n").Replace("\r","\n").Trim().TrimStart('\uFEFF');if(value.Length==0||Encoding.UTF8.GetByteCount(value)>240*1024)return null;
  string synced="",plain="";
  if(Library.Lrc(value).Count>0)synced=value;
  else if(value.Contains("-->")){
   var lines=new List<string>();
   foreach(var block in System.Text.RegularExpressions.Regex.Split(value,@"\n\s*\n")){
    var match=System.Text.RegularExpressions.Regex.Match(block,@"(?m)^\s*(\d{1,3}):(\d{2}):(\d{2})[,.](\d{3})\s*-->[^\n]*\n");
    if(!match.Success)continue;
    int h=int.Parse(match.Groups[1].Value),m=int.Parse(match.Groups[2].Value),sec=int.Parse(match.Groups[3].Value),ms=int.Parse(match.Groups[4].Value);
    var words=block[(match.Index+match.Length)..].Replace("\n"," ").Trim();if(m>=60||sec>=60||words.Length==0)continue;
    lines.Add($"[{h*60+m:00}:{sec:00}.{ms/10:00}] {words}");
   }
   synced=string.Join("\n",lines);if(synced.Length==0)return null;
  }else plain=value;
  return new ManualLyric(Guid.NewGuid().ToString(),title,artist,"",duration,synced,plain);
 }
 void EditCover(Entry item,string title,string artist,Window owner){
  var w=new Window{Title=I18n.T("Artwork"),Owner=owner,Width=620,Height=500,Background=panel,Foreground=ink,WindowStartupLocation=WindowStartupLocation.CenterOwner};var root=new DockPanel{Margin=new Thickness(15)};w.Content=root;
  var head=new StackPanel();DockPanel.SetDock(head,Dock.Top);root.Children.Add(head);
  var query=new TextBox{Text=(title+" "+artist).Trim()};head.Children.Add(query);var note=new TextBlock{TextWrapping=TextWrapping.Wrap};var tools=new WrapPanel();head.Children.Add(tools);head.Children.Add(note);
  var list=new WrapPanel();root.Children.Add(new ScrollViewer{Content=list,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});
  var cancel=new CancellationTokenSource();w.Closed+=(_,_)=>cancel.Cancel();
  void Apply(BitmapSource art){SongArtwork.SaveManual(item.Location,art);if(!SongArtwork.HasManual(item.Location)){note.Text=I18n.T("Playback error");return;}if(current?.Location==item.Location)cover.Source=art;UpdateVisibleSong(item,art);note.Text=I18n.T("Artwork saved");}
  tools.Children.Add(B("Choose local image",()=>{var file=new OpenFileDialog{Filter="Images|*.png;*.jpg;*.jpeg;*.bmp;*.webp"};if(file.ShowDialog(w)==true){try{if(new FileInfo(file.FileName).Length>12*1024*1024)return;Apply(Bitmap(File.ReadAllBytes(file.FileName)));}catch(Exception ex){note.Text=ex.Message;}}}));
  tools.Children.Add(B("Search artwork",async()=>{list.Children.Clear();try{using var data=await Providers.Json(Providers.Query("https://itunes.apple.com/search",("term",query.Text),("entity","song"),("country","vn"),("limit","24")),cancel.Token);var seen=new HashSet<string>();foreach(var row in data.RootElement.GetProperty("results").EnumerateArray()){var raw=row.Text("artworkUrl100");if(!Uri.TryCreate(raw,UriKind.Absolute,out var u)||u.Scheme!="https"||!seen.Add(raw))continue;var url=raw.Replace("100x100","600x600");var label=row.Text("trackName")+"\n"+row.Text("artistName");var tile=new StackPanel{Width=118};var preview=new WImage{Width=100,Height=100,Stretch=Stretch.UniformToFill};tile.Children.Add(preview);tile.Children.Add(new TextBlock{Text=label,TextWrapping=TextWrapping.Wrap,MaxHeight=46});var pick=B("Use",async()=>{try{Apply(Bitmap(await Providers.Bytes(url,cancel.Token,cap:12*1024*1024)));}catch(Exception ex){note.Text=ex.Message;}});pick.Content=tile;list.Children.Add(pick);try{preview.Source=Bitmap(await Providers.Bytes(raw,cancel.Token,cap:1024*1024));}catch when(!cancel.IsCancellationRequested){}}if(list.Children.Count==0)note.Text=I18n.T("No artwork found");}catch when(cancel.IsCancellationRequested){}catch(Exception ex){note.Text=ex.Message;}}));w.ShowDialog();
 }

 bool sharingCommunityLyrics;
 void ShowCommunityReceipt(string message,string url,Window owner,bool vi,string title,string artist){
  var receipt=new Window{Title=message,Width=480,SizeToContent=SizeToContent.Height,WindowStartupLocation=WindowStartupLocation.CenterScreen,Background=panel,Foreground=ink,ResizeMode=ResizeMode.NoResize};
  if(owner.IsVisible){receipt.Owner=owner;receipt.WindowStartupLocation=WindowStartupLocation.CenterOwner;}
  var body=new StackPanel{Margin=new Thickness(16)};receipt.Content=body;
  body.Children.Add(new TextBlock{Text=message,TextWrapping=TextWrapping.Wrap});
  var link=new TextBox{Text=url,IsReadOnly=true,Margin=new Thickness(0,10,0,8)};body.Children.Add(link);
  var attribution=Library.ExportCredit;
  body.Children.Add(new TextBlock{Text=attribution,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,8)});
  string shareText=title+" — "+artist+"\n"+url+"\n\n"+attribution;
  var buttons=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right};body.Children.Add(buttons);
  buttons.Children.Add(B(vi?"Mở liên kết":"Open link",()=>{OpenExternalUrl(url,msg=>PopupTheme.Show(msg));}));
  buttons.Children.Add(B(vi?"Sao chép bài chia sẻ":"Copy share message",()=>{try{Clipboard.SetText(shareText);}catch(Exception ex){PopupTheme.Show(ex.Message);}}));
  buttons.Children.Add(B(vi?"Sao chép liên kết":"Copy link",()=>{try{Clipboard.SetText(url);}catch(Exception ex){PopupTheme.Show(ex.Message);}}));
  buttons.Children.Add(B(vi?"Đóng":"Close",receipt.Close));receipt.ShowDialog();
 }
 Button CommunityShareButton(Entry item,Func<string> title,Func<string> artist,Window owner,Func<string>? imported=null){
  bool vi=I18n.Language=="vi";
  var shareContent=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};shareContent.Children.Add(new TextBlock{Text=vi?"Chia sẻ lời":"Share lyrics",VerticalAlignment=VerticalAlignment.Center});var shareArrow=Glyph("chevronDown",ink,12,1.8);shareArrow.Margin=new Thickness(5,0,0,0);shareContent.Children.Add(shareArrow);var button=B("",()=>{});button.Content=shareContent;
  var menu=new ContextMenu();
  void Add(string label,Action action){var row=new MenuItem{Header=label};row.Click+=(_,_)=>action();menu.Items.Add(row);}
  void ShareText(string text){
   var parsed=ParseImportedLyrics(text,title(),artist(),current?.Location==item.Location?player.Length/1000.0:0);
   ShareCommunityLyrics(item,title(),artist(),parsed==null?new List<Lyric>():Library.Lrc(parsed.Synced),0,owner,parsed?.Plain??"");
  }
  Add(vi?"Chia sẻ lời đang dùng":"Share current lyrics",()=>ShareCommunityLyrics(item,title(),artist(),lyrics.ToList(),lyricOffset,owner,plainLyrics));
  var currentRow=(MenuItem)menu.Items[0];
  if(imported!=null)Add(vi?"Chia sẻ lời vừa nhập":"Share imported lyrics",()=>ShareText(imported()));
  Add(vi?"Chọn tệp LRC / TXT / SRT":"Choose LRC / TXT / SRT file",()=>{
   var picker=new OpenFileDialog{Filter="Lyrics|*.lrc;*.txt;*.srt"};
   if(picker.ShowDialog(owner)!=true)return;
   try{if(new FileInfo(picker.FileName).Length>240*1024)throw new Exception(I18n.T("Lyrics file is too large"));ShareText(File.ReadAllText(picker.FileName));}catch(Exception ex){PopupTheme.Show(owner,ex.Message);}
  });
  menu.Opened+=(_,_)=>{currentRow.IsEnabled=current?.Location==item.Location&&CanExportLyrics&&!sharingCommunityLyrics;};
  button.Click+=(_,_)=>{if(sharingCommunityLyrics)return;menu.PlacementTarget=button;menu.IsOpen=true;};return button;
 }
 async void ShareCommunityLyrics(Entry item,string title,string artist,List<Lyric> rows,double offset,Window owner,string plainText=""){
  if(sharingCommunityLyrics)return;
  bool vi=I18n.Language=="vi";
  string label=vi?"Chia sẻ lời lên LRCLIB":"Share lyrics to LRCLIB";
  double duration=current?.Location==item.Location?player.Length/1000.0:0;
  title=title.Trim();artist=artist.Trim();
 var sourceRows=rows;var unsignedRows=sourceRows.Where(l=>!Library.IsExportCredit(l.Text)).ToList();double? lastSung=unsignedRows.Where(l=>!string.IsNullOrWhiteSpace(l.Text)).Select(l=>(double?)l.Seconds).Max();var unsignedWithoutTrailingBlank=lastSung.HasValue?unsignedRows.Where(l=>!(string.IsNullOrWhiteSpace(l.Text)&&l.Seconds>lastSung.Value)).ToList():unsignedRows;string synced=Library.ExportLyrics(unsignedWithoutTrailingBlank,"",true,offset),plain=Library.WithoutExportCredit(Library.ExportLyrics(unsignedRows,unsignedRows.Count==0?plainText:"",false)).Trim(),signedSynced=synced;if(unsignedRows.Count>0&&lastSung.HasValue){var existingCredit=sourceRows.FirstOrDefault(l=>Library.IsExportCredit(l.Text)&&double.IsFinite(l.Seconds)&&l.Seconds>lastSung.Value&&l.Seconds-offset>=0&&l.Seconds-offset<=duration+.5);if(existingCredit!=null){signedSynced=Library.ExportLyrics(unsignedRows.Concat(new[]{new Lyric(existingCredit.Seconds,Library.ExportCredit)}).OrderBy(l=>l.Seconds).ToList(),"",true,offset);}else{string autoCredited=Library.CreditedLyrics(Library.ExportLyrics(unsignedRows,"",true,offset),true,duration).Trim();if(!string.IsNullOrWhiteSpace(autoCredited))signedSynced=autoCredited;}}bool hasContributorCredit=signedSynced!=synced;bool includeCredit=hasContributorCredit;rows=unsignedRows;
  if(!double.IsFinite(duration)||duration<=0||duration>=86400||title.Length==0||artist.Length==0||string.IsNullOrWhiteSpace(plain)||rows.Any(l=>!double.IsFinite(l.Seconds)||l.Seconds-offset<0||l.Seconds-offset>duration+.5)||Encoding.UTF8.GetByteCount(synced)+Encoding.UTF8.GetByteCount(plain)>480*1024){
   PopupTheme.Show(owner,vi?"Cần phát đúng bài và có lời, tên bài, ca sĩ hợp lệ.":"Play this recording and provide valid lyrics, title and artist.",label);return;
  }
  string album=title;
  var confirm=new Window{Owner=owner,Title=label,Width=440,SizeToContent=SizeToContent.Height,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink,ResizeMode=ResizeMode.NoResize};
  var body=new StackPanel{Margin=new Thickness(16)};confirm.Content=body;
  body.Children.Add(new TextBlock{Text=title+" — "+artist+" · "+Time((long)(duration*1000))+" · "+(synced.Length==0?"TXT":"LRC"),TextWrapping=TextWrapping.Wrap});
  body.Children.Add(new TextBlock{Text=vi?"Chỉ xác nhận nếu có quyền chia sẻ và đã nghe kiểm tra đồng bộ. Lời và thông tin bài hát sẽ công khai.":"Confirm only if you have permission to share and have checked synchronization by listening. Lyrics and metadata will be public.",TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,12,0,8)});
  body.Children.Add(new TextBlock{Text="Album"});var albumBox=new TextBox{Text=album};body.Children.Add(albumBox);
  var creditBox=new CheckBox{Content=vi?"Giữ chữ ký đóng góp":"Keep contributor credit",IsChecked=includeCredit,IsEnabled=hasContributorCredit,Margin=new Thickness(0,8,0,0),Foreground=ink};if(hasContributorCredit)body.Children.Add(creditBox);
var buttons=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right};body.Children.Add(buttons);
  buttons.Children.Add(B("Cancel",confirm.Close));buttons.Children.Add(B(vi?"Xác nhận chia sẻ":"Confirm sharing",()=>confirm.DialogResult=true));
  if(confirm.ShowDialog()!=true)return;
includeCredit=hasContributorCredit&&creditBox.IsChecked==true;synced=includeCredit?signedSynced:synced;
  album=albumBox.Text.Trim();sharingCommunityLyrics=true;status.Text=vi?"Đang chia sẻ lời…":"Sharing lyrics…";
  try{
   using var http=new System.Net.Http.HttpClient{Timeout=TimeSpan.FromSeconds(30)};
   http.DefaultRequestHeaders.UserAgent.ParseAdd("OpenMediaPlayer/1.0 (+https://github.com/trisanghy/open-media-player)");
   string query="https://lrclib.net/api/get?track_name="+Uri.EscapeDataString(title)+"&artist_name="+Uri.EscapeDataString(artist)+"&album_name="+Uri.EscapeDataString(album)+"&duration="+((int)Math.Round(duration)).ToString(System.Globalization.CultureInfo.InvariantCulture);
   using var existing=await http.GetAsync(query);
   if(existing.IsSuccessStatusCode){
    using var json=JsonDocument.Parse(await existing.Content.ReadAsStringAsync());
    bool Has(string key)=>json.RootElement.TryGetProperty(key,out var value)&&value.ValueKind==JsonValueKind.String&&!string.IsNullOrWhiteSpace(value.GetString());
    if(Has("syncedLyrics")||(synced.Length==0&&Has("plainLyrics"))){
     string url=json.RootElement.TryGetProperty("id",out var id)&&id.TryGetInt64(out long number)?"https://lrclib.net/api/get/"+number:query;
     ShowCommunityReceipt(vi?"LRCLIB đã có lời cho bản thu này.":"Lyrics already exist for this recording.",url,owner,vi,title,artist);return;
    }
   }else if((int)existing.StatusCode!=404)throw new Exception("LRCLIB lookup: HTTP "+(int)existing.StatusCode);
   using var challengeResponse=await http.PostAsync("https://lrclib.net/api/request-challenge",null);
   challengeResponse.EnsureSuccessStatusCode();
   using var challenge=JsonDocument.Parse(await challengeResponse.Content.ReadAsStringAsync());
   var prefix=challenge.RootElement.GetProperty("prefix").GetString()??throw new Exception("Missing challenge prefix");
   var target=Convert.FromHexString(challenge.RootElement.GetProperty("target").GetString()??"");
   if(target.Length!=32)throw new Exception("Invalid LRCLIB challenge");
   string token=await Task.Run(()=>{
    var deadline=DateTime.UtcNow.AddSeconds(120);
    for(ulong nonce=0;;nonce++){
     if(nonce%4096==0&&DateTime.UtcNow>deadline)throw new TimeoutException("LRCLIB challenge timed out. Retry later.");
     string number=nonce.ToString(System.Globalization.CultureInfo.InvariantCulture);
     byte[] hash=System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(prefix+number));
     int compare=0;for(int i=0;i<32;i++){compare=hash[i].CompareTo(target[i]);if(compare!=0)break;}
     if(compare<0)return prefix+":"+number;
    }
   });
   using var upload=new System.Net.Http.HttpRequestMessage(System.Net.Http.HttpMethod.Post,"https://lrclib.net/api/publish");
   upload.Headers.Add("X-Publish-Token",token);
   upload.Content=new System.Net.Http.StringContent(JsonSerializer.Serialize(new{trackName=title,artistName=artist,albumName=album,duration,plainLyrics=plain,syncedLyrics=synced}),Encoding.UTF8,"application/json");
   using var result=await http.SendAsync(upload);
   if((int)result.StatusCode!=201)throw new Exception("LRCLIB publish: HTTP "+(int)result.StatusCode);
   status.Text=vi?"LRCLIB đã tiếp nhận — đang xác minh":"LRCLIB accepted — verifying";
   string search="https://lrclib.net/api/search?track_name="+Uri.EscapeDataString(title)+"&artist_name="+Uri.EscapeDataString(artist);
   string link=search;bool verified=false;
   string Normalize(string value)=>value.Replace("\r\n","\n").Trim();
   string Field(JsonElement row,string key)=>row.TryGetProperty(key,out var v)&&v.ValueKind==JsonValueKind.String?v.GetString()??"":"";
   bool Same(string a,string b)=>string.Equals(Normalize(a),Normalize(b),StringComparison.OrdinalIgnoreCase);
   bool Matches(JsonElement row)=>Same(Field(row,"trackName"),title)&&Same(Field(row,"artistName"),artist)&&(album.Length==0||Same(Field(row,"albumName"),album))&&row.TryGetProperty("duration",out var d)&&d.TryGetDouble(out double seconds)&&Math.Abs(seconds-duration)<=2&&Normalize(Field(row,synced.Length==0?"plainLyrics":"syncedLyrics"))==Normalize(synced.Length==0?plain:synced);
   http.DefaultRequestHeaders.CacheControl=new System.Net.Http.Headers.CacheControlHeaderValue{NoCache=true};
   foreach(int delay in new[]{0,2000,5000,10000}){
    if(delay>0)await Task.Delay(delay);
    foreach(string lookup in new[]{query,search}){
     try{
      using var check=await http.GetAsync(lookup);
      if(!check.IsSuccessStatusCode)continue;
      using var found=JsonDocument.Parse(await check.Content.ReadAsStringAsync());
      var candidates=found.RootElement.ValueKind==JsonValueKind.Array?found.RootElement.EnumerateArray().ToArray():new[]{found.RootElement};
      foreach(var row in candidates){
       if(!Matches(row)||!row.TryGetProperty("id",out var id)||!id.TryGetInt64(out long number)||number<=0)continue;
       string candidate="https://lrclib.net/api/get/"+number;
       using var proof=await http.GetAsync(candidate);
       if(!proof.IsSuccessStatusCode)continue;
       using var record=JsonDocument.Parse(await proof.Content.ReadAsStringAsync());
       if(!Matches(record.RootElement)||!record.RootElement.TryGetProperty("id",out var proofId)||!proofId.TryGetInt64(out long actualId)||actualId!=number)continue;
       link=candidate;verified=true;break;
      }
     }catch{}
     if(verified)break;
    }
    if(verified)break;
   }
   if(verified){
    status.Text=vi?"Đã chia sẻ lên LRCLIB":"Shared to LRCLIB";
    ShowCommunityReceipt(status.Text,link,owner,vi,title,artist);
   }else{
    status.Text=vi?"LRCLIB đã tiếp nhận — chưa xác minh":"LRCLIB accepted — not verified";
    var pending=PopupTheme.Show(owner,vi?"HTTP 201 nhưng chưa tìm thấy bản ghi công khai khớp. Chưa có liên kết chia sẻ hợp lệ. Không đăng lại chỉ vì tra cứu chưa thấy.\n\nTìm trên LRCLIB?":"HTTP 201, but no matching public record is visible yet. No verified share link. Do not republish merely because lookup is pending.\n\nSearch LRCLIB?",status.Text,MessageBoxButton.YesNo);
    if(pending==MessageBoxResult.Yes)OpenExternalUrl(search,msg=>{status.Text=vi?"Chia sẻ thất bại":"Sharing failed";PopupTheme.Show(status.Text+"\n"+msg,label);});
   }
  }catch(Exception ex){status.Text=vi?"Chia sẻ thất bại":"Sharing failed";PopupTheme.Show(status.Text+"\n"+ex.Message,label);}finally{sharingCommunityLyrics=false;}
 }
 void ImportSongLyrics(Entry item,string title,string artist,Window? owner=null){
  var dialog=new Window{Title=I18n.T("Import lyrics"),Owner=owner??this,Width=600,Height=440,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var root=new DockPanel{Margin=new Thickness(16)};dialog.Content=root;
  var header=new StackPanel();DockPanel.SetDock(header,Dock.Top);root.Children.Add(header);
  header.Children.Add(new TextBlock{Text=I18n.T("Import an LRC, SRT or TXT file, or paste lyrics below."),TextWrapping=TextWrapping.Wrap});
  var editor=new TextBox{AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,FontFamily=new FontFamily("Consolas")};
  var note=new TextBlock{TextWrapping=TextWrapping.Wrap};var tools=new WrapPanel();
  tools.Children.Add(B("Choose lyrics file",()=>{var f=new OpenFileDialog{Filter="LRC / SRT / TXT|*.lrc;*.srt;*.txt"};if(f.ShowDialog(dialog)!=true)return;try{if(new FileInfo(f.FileName).Length>240*1024){note.Text=I18n.T("Lyrics file is too large");return;}editor.Text=File.ReadAllText(f.FileName);}catch(Exception ex){note.Text=ex.Message;}}));
  var combined=B("Copy prompt + music + lyrics",()=>note.Text=CopyLyricsPackage(item,title,artist,editor.Text));combined.IsEnabled=item.Uri.IsFile;tools.Children.Add(combined);
  var lightCancel=new CancellationTokenSource();dialog.Closed+=(_,_)=>lightCancel.Cancel();
  var lightLabel=new StackPanel();
  lightLabel.Children.Add(new TextBlock{Text=I18n.Language=="vi"?"Xuất TXT AI Free":"Export AI Free TXT"});
  lightLabel.Children.Add(new TextBlock{Text=I18n.Language=="vi"?"(Dùng cho AI bản free hoặc hết hạn mức)":"(For free AI or when limits are reached)",FontSize=10,Opacity=.75,TextWrapping=TextWrapping.Wrap});
  var light=new Button{Content=lightLabel,Margin=new Thickness(3),Padding=new Thickness(8,4,8,4),IsEnabled=item.Uri.IsFile};
  light.Click+=async(_,_e)=>{
   var save=new SaveFileDialog{Filter="Text file|*.txt",FileName=Path.GetFileNameWithoutExtension(item.Uri.LocalPath)+".AI-Free.txt"};
   if(save.ShowDialog(dialog)!=true)return;
   string plain="";var dur=current?.Location==item.Location?player.Length/1000.0:0;
   if(!string.IsNullOrWhiteSpace(editor.Text)&&ParseImportedLyrics(editor.Text,title,artist,dur) is ManualLyric imported)
    plain=Library.ExportLyrics(Library.Lrc(imported.Synced),imported.DisplayText,false);
   else if(current?.Location==item.Location)plain=Library.ExportLyrics(lyrics,plainLyrics,false);
   if(string.IsNullOrWhiteSpace(plain))foreach(var sidecar in Library.Sidecars(item.Uri,".lrc",".txt",".srt")){
    try{if(!File.Exists(sidecar)||new FileInfo(sidecar).Length>240*1024)continue;if(ParseImportedLyrics(File.ReadAllText(sidecar),title,artist,dur) is ManualLyric parsed){plain=Library.ExportLyrics(Library.Lrc(parsed.Synced),parsed.DisplayText,false);if(!string.IsNullOrWhiteSpace(plain))break;}}catch(IOException){}catch(UnauthorizedAccessException){}
   }
   light.IsEnabled=false;bool vi=I18n.Language=="vi";note.Text=vi?"Đang phân tích âm thanh…":"Analyzing audio…";
   try{
    var words=plain;var token=lightCancel.Token;var output=save.FileName;var localPath=item.Uri.LocalPath;
    var content=await Task.Run(()=>LightLyricsExport.Package(localPath,title,artist,words,vi,token),token);
    token.ThrowIfCancellationRequested();
    await File.WriteAllTextAsync(output,content,new UTF8Encoding(false),token);
    note.Text=vi?"Đã xuất TXT AI Free. Chỉ cần tải tệp này lên AI.":"AI Free TXT saved. Upload this single file to your AI.";
   }catch(OperationCanceledException){}catch(Exception ex){note.Text=ex.Message;}finally{light.IsEnabled=item.Uri.IsFile;}
  };tools.Children.Add(light);header.Children.Add(tools);

  var footer=new StackPanel();DockPanel.SetDock(footer,Dock.Bottom);root.Children.Add(footer);footer.Children.Add(note);
  var actions=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right};footer.Children.Add(actions);actions.Children.Add(B("Cancel",dialog.Close));
  actions.Children.Add(CommunityShareButton(item,()=>title,()=>artist,dialog,()=>editor.Text));
  actions.Children.Add(B("Use lyrics",()=>{var result=ParseImportedLyrics(editor.Text,title,artist,current?.Location==item.Location?player.Length/1000.0:0);if(result==null){note.Text=I18n.T("Invalid lyrics format");return;}var selection=new SelectedLyric(result,result.HasTiming);prefs.SelectedLyrics[item.Location]=selection;prefs.LyricOffsets.Remove(item.Location);prefs.Save();if(current?.Location==item.Location){enrichment?.Cancel();lyricOffset=0;ApplySelectedLyrics(selection);}dialog.DialogResult=true;}));
  root.Children.Add(editor);dialog.ShowDialog();
 }

 void ApplySelectedLyrics(SelectedLyric selection){SetLyrics(selection.Timed?Library.Lrc(selection.Result.Synced):new List<Lyric>(),selection.Result.DisplayText);}
 void EditSong(Entry item,bool findLyrics=false){
  if(item.Kind!="Music")return;
  var dialog=new Window{Title=I18n.T("Edit song information"),Owner=this,Width=710,Height=570,MinWidth=460,MinHeight=360,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dialogRoot=new DockPanel{Background=panel,Margin=new Thickness(0)};dialog.Content=dialogRoot;
  var stack=new StackPanel{Margin=new Thickness(20)};var editorScroll=new ScrollViewer{Content=stack,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled};
  var title=new TextBox{Text=SongTitle(item)};var artist=new TextBox{Text=SongArtist(item)};
  stack.Children.Add(new TextBlock{Text=I18n.T("Song title")});stack.Children.Add(title);stack.Children.Add(new TextBlock{Text=I18n.T("Artist")});stack.Children.Add(artist);
  stack.Children.Add(new TextBlock{Text=I18n.T("Search all artists and versions"),TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,8,0,4)});
  var lyricQuery=new TextBox{Text=(title.Text+" "+artist.Text).Trim(),Margin=new Thickness(0,0,0,6)};stack.Children.Add(lyricQuery);
  var message=new TextBlock{TextWrapping=TextWrapping.Wrap};var results=new ListBox{Height=230,Visibility=Visibility.Collapsed};var timed=new CheckBox{Content=I18n.T("Use synced timestamps"),Foreground=ink,IsEnabled=false};
  var duration=current?.Location==item.Location?player.Length/1000.0:0;
  CancellationTokenSource? searchToken=null;
  async Task Search(){
   var query=lyricQuery.Text.Trim();if(query.Length==0)return;
   searchToken?.Cancel();searchToken=new();var token=searchToken.Token;
   var previous=results.Items.OfType<ListBoxItem>().Select(x=>x.Tag).OfType<ManualLyric>().ToList();var selected=(results.SelectedItem as ListBoxItem)?.Tag as ManualLyric;bool oldTiming=timed.IsChecked==true;
   message.Text=I18n.T("Searching lyrics…");
   try{var rows=await LyricsLookup.SearchManual(title.Text,artist.Text,duration,token,query);if(token.IsCancellationRequested)return;
    rows=LyricsLookup.MergeManual(previous.Concat(rows),title.Text,artist.Text,duration,query);results.Items.Clear();
    foreach(var row in rows){
     var detail=new StackPanel{Margin=new Thickness(4)};
     detail.Children.Add(new TextBlock{Text=row.Title+" · "+row.Artist,TextWrapping=TextWrapping.Wrap,Foreground=ink});
     detail.Children.Add(new TextBlock{Text=(string.IsNullOrWhiteSpace(row.Album)?"":row.Album+" · ")+Time((long)(row.Duration*1000))+" · "+I18n.T(row.HasTiming?"Synced lyrics":"Plain lyrics"),TextWrapping=TextWrapping.Wrap,Foreground=row.HasTiming?new SolidColorBrush(Color.FromRgb(0,194,84)):ink});
     results.Items.Add(new ListBoxItem{Tag=row,Content=detail});
    }
    if(selected!=null){results.SelectedItem=results.Items.OfType<ListBoxItem>().FirstOrDefault(x=>(x.Tag as ManualLyric)?.Id==selected.Id);if(timed.IsEnabled)timed.IsChecked=oldTiming;}
    results.Visibility=rows.Count>0?Visibility.Visible:Visibility.Collapsed;message.Text=rows.Count==0?I18n.T("No lyric versions found"):rows.Count.ToString();
   }catch when(token.IsCancellationRequested){}catch{message.Text=I18n.T("Lyric search failed");}
  }
  lyricQuery.KeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Enter){e.Handled=true;_=Search();}};
  var actions=new StackPanel{Orientation=Orientation.Horizontal};actions.Children.Add(B("Find lyrics",()=>_=Search()));actions.Children.Add(B("Artwork",()=>EditCover(item,title.Text,artist.Text,dialog)));actions.Children.Add(B("Lyrics typography",ShowLyricTypography));actions.Children.Add(B(I18n.Language=="vi"?"Xóa kết quả":"Clear results",()=>{searchToken?.Cancel();results.Items.Clear();message.Text="";results.Visibility=Visibility.Collapsed;}));stack.Children.Add(actions);
  stack.Children.Add(new TextBlock{Text=I18n.Language=="vi"?"Nhiều từ khóa: cách nhau bằng ;":"Multiple keywords: separate with ;",TextWrapping=TextWrapping.Wrap});
  stack.Children.Add(timed);stack.Children.Add(new TextBlock{Text=I18n.T("Other recordings may need lyric timing adjustments."),TextWrapping=TextWrapping.Wrap});stack.Children.Add(message);stack.Children.Add(results);
  var use=B("Save",()=>{
   if(string.IsNullOrWhiteSpace(title.Text))return;
   prefs.MetadataOverrides[item.Location]=new[]{title.Text.Trim(),artist.Text.Trim()};
   var row=(results.SelectedItem as ListBoxItem)?.Tag as ManualLyric;
   SelectedLyric? selection=null;
   if(row!=null){selection=new SelectedLyric(row,timed.IsChecked==true&&row.HasTiming);prefs.SelectedLyrics[item.Location]=selection;prefs.LyricOffsets.Remove(item.Location);}
   prefs.Save();
   if(current?.Location==item.Location){
    enrichment?.Cancel();
    if(selection!=null){lyricOffset=0;ApplySelectedLyrics(selection);}else SetLyrics(new());
    _=Enrich(item,true);
   }
   Render();dialog.Close();
  });use.IsEnabled=!string.IsNullOrWhiteSpace(title.Text);
  title.TextChanged+=(_,_)=>use.IsEnabled=!string.IsNullOrWhiteSpace(title.Text);
  results.SelectionChanged+=(_,_)=>{var row=(results.SelectedItem as ListBoxItem)?.Tag as ManualLyric;use.Content=row==null?I18n.T("Save"):(I18n.Language=="vi"?"Lưu và sử dụng lời":"Save and use lyrics");timed.IsEnabled=row?.HasTiming==true;timed.IsChecked=row!=null&&row.HasTiming&&LyricsLookup.ArtistSimilarity(row.Artist,artist.Text)>=.65&&LyricsLookup.DurationCompatible(duration,row.Duration,LyricsLookup.TitleSimilarity(new[]{title.Text},row.Title),LyricsLookup.ArtistSimilarity(row.Artist,artist.Text));};
  var footer=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right};footer.Children.Add(B("Cancel",dialog.Close));if(current?.Location==item.Location){var lrcExport=B(I18n.T("Export lyrics")+" (LRC)",()=>ExportLyrics(true,dialog));lrcExport.IsEnabled=CanExportLyrics&&lyrics.Count>0;footer.Children.Add(lrcExport);var txtExport=B(I18n.T("Export lyrics")+" (TXT)",()=>ExportLyrics(false,dialog));txtExport.IsEnabled=CanExportLyrics;footer.Children.Add(txtExport);footer.Children.Add(CommunityShareButton(item,()=>title.Text,()=>artist.Text,dialog));}footer.Children.Add(B("Import lyrics",()=>ImportSongLyrics(item,title.Text,artist.Text,dialog)));footer.Children.Add(B("Copy AI lyrics prompt",()=>{CopyLyricsPrompt(item,title.Text,artist.Text);message.Text=I18n.T("Prompt copied");}));footer.Children.Add(use);footer.Margin=new Thickness(12);DockPanel.SetDock(footer,Dock.Bottom);dialogRoot.Children.Add(footer);dialogRoot.Children.Add(editorScroll);
  dialog.Closed+=(_,_)=>searchToken?.Cancel();if(findLyrics)dialog.Loaded+=(_,_)=>_=Search();
  if(Environment.GetEnvironmentVariable("CI")=="true"&&Environment.GetEnvironmentVariable("OMP_LAYOUT_REPORT") is string capturePath){dialog.Loaded+=(_,_)=>dialog.Dispatcher.BeginInvoke(DispatcherPriority.ContextIdle,new Action(()=>{try{dialog.UpdateLayout();if(Environment.GetEnvironmentVariable("OMP_SCREENSHOTS")!="1")return;var image=new RenderTargetBitmap((int)Math.Ceiling(dialogRoot.ActualWidth),(int)Math.Ceiling(dialogRoot.ActualHeight),96,96,PixelFormats.Pbgra32);image.Render(dialogRoot);var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(image));using var output=File.Create(Path.Combine(Path.GetDirectoryName(capturePath)!,"lyrics-editor-win.png"));png.Save(output);}finally{dialog.Close();}}));}
  dialog.ShowDialog();
 }
 ThumbButtonInfo? quickPlay;bool? quickPlaying;
 static ImageSource QuickIcon(string path){var image=new DrawingImage(new GeometryDrawing(Brushes.White,null,Geometry.Parse(path)));image.Freeze();return image;}
 void ConfigureQuickControls(){ResetCombinedQuick();TaskbarItemInfo.ThumbButtonInfos.Clear();quickPlay=null;quickPlaying=null;if(!prefs.QuickControls)return;void Add(string label,string path,Action action,bool play=false){var button=new ThumbButtonInfo{Description=I18n.T(label),ImageSource=QuickIcon(path),DismissWhenClicked=false};button.Click+=(_,_)=>action();TaskbarItemInfo.ThumbButtonInfos.Add(button);if(play)quickPlay=button;}if(prefs.CombinedQuickControls){Add("Play / Pause","M 5,3 L 21,12 5,21 Z",CombinedQuickClick,true);UpdateQuickControls();return;}Add("Previous","M 2,3 L 5,3 5,21 2,21 Z M 6,12 L 20,3 20,21 Z",Previous);Add("Play / Pause","M 5,3 L 21,12 5,21 Z",Toggle,true);Add("Next","M 19,3 L 22,3 22,21 19,21 Z M 18,12 L 4,3 4,21 Z",Next);UpdateQuickControls();}
 void UpdateQuickControls(){if(quickPlay==null)return;bool playing=player.IsPlaying;if(quickPlaying!=playing){quickPlaying=playing;quickPlay.ImageSource=QuickIcon(playing?"M 5,3 L 10,3 10,21 5,21 Z M 14,3 L 19,3 19,21 14,21 Z":"M 5,3 L 21,12 5,21 Z");}foreach(var button in TaskbarItemInfo.ThumbButtonInfos)button.IsEnabled=current!=null&&current.Kind!="Photos";}
 sealed record PreviewVersion(string Sha,string Name,string Digest,long RunId,DateTime Date,string DownloadUrl=""){
  public string Label=>Sha[..8]+" · "+Date.ToLocalTime().ToString("yyyy-MM-dd HH:mm")+" · "+Name;
 }
 static readonly System.Net.Http.HttpClient UpdateHttp=new(){Timeout=TimeSpan.FromSeconds(30)};
 async Task<List<PreviewVersion>> AvailableVersions(){
  var result=new List<PreviewVersion>();
  using var request=new System.Net.Http.HttpRequestMessage(System.Net.Http.HttpMethod.Get,"https://api.github.com/repos/trisanghy/open-media-player/actions/artifacts?per_page=100");
  request.Headers.UserAgent.ParseAdd("OpenMediaPlayer-Windows");using var response=await UpdateHttp.SendAsync(request);response.EnsureSuccessStatusCode();using var data=JsonDocument.Parse(await response.Content.ReadAsStringAsync());
  const string prefix="OpenMediaPlayer-Windows-x64-preview-";
  foreach(var item in data.RootElement.GetProperty("artifacts").EnumerateArray()){
   string name=item.Text("name");if(!name.StartsWith(prefix,StringComparison.Ordinal)||item.GetProperty("expired").GetBoolean())continue;
   string sha=name[prefix.Length..],digest=item.Text("digest");
   if(!System.Text.RegularExpressions.Regex.IsMatch(sha,@"^[a-f0-9]{40}$")||!System.Text.RegularExpressions.Regex.IsMatch(digest,@"^sha256:[a-fA-F0-9]{64}$"))continue;
   if(!item.TryGetProperty("workflow_run",out var run)||run.Text("head_sha")!=sha||run.Text("head_branch")!="experiment/open-media-player-lab")continue;
   result.Add(new PreviewVersion(sha,"Windows x64",digest[7..],run.GetProperty("id").GetInt64(),item.GetProperty("created_at").GetDateTime(),item.Text("archive_download_url")));
  }
  return result.OrderByDescending(v=>v.Date).DistinctBy(v=>v.Sha).ToList();
 }
 async Task<string> StageVersion(PreviewVersion version,string zip){
  return await Task.Run(()=>{
   using(var input=File.OpenRead(zip)){string hash=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(input));if(!hash.Equals(version.Digest,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("SHA-256 mismatch. Download the original GitHub Actions artifact ZIP.");}
   var root=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"OpenMediaPlayer","versions");Directory.CreateDirectory(root);
   var dest=Path.Combine(root,version.Sha+"-"+Guid.NewGuid().ToString("N")[..8]);Directory.CreateDirectory(dest);
   try{
    using var archive=System.IO.Compression.ZipFile.OpenRead(zip);long total=0;
    foreach(var entry in archive.Entries){
     total+=entry.Length;if(total>2L*1024*1024*1024)throw new InvalidDataException("Archive too large");
     var path=Path.GetFullPath(Path.Combine(dest,entry.FullName));if(!path.StartsWith(dest+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Invalid archive path");
     if(entry.Name.Length==0){Directory.CreateDirectory(path);continue;}
     Directory.CreateDirectory(Path.GetDirectoryName(path)!);System.IO.Compression.ZipFileExtensions.ExtractToFile(entry,path,false);
    }
    var exe=Path.Combine(dest,"OpenMediaPlayer.exe");if(!File.Exists(exe))throw new InvalidDataException("Missing Windows executable");
    var info=FileVersionInfo.GetVersionInfo(exe);if(info.ProductVersion?.Contains(version.Sha,StringComparison.OrdinalIgnoreCase)!=true)throw new InvalidDataException("Version metadata mismatch");
    return exe;
   }catch{try{Directory.Delete(dest,true);}catch{}throw;}
  });
 }
 static string? TryReadGhToken(){try{using var p=Process.Start(new ProcessStartInfo("gh","auth token"){UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true,WindowStyle=ProcessWindowStyle.Hidden});if(p==null)return null;var outTask=p.StandardOutput.ReadToEndAsync();if(!p.WaitForExit(5000)){try{p.Kill();}catch{}return null;}string token=outTask.Wait(1000)?outTask.Result.Trim():"";return p.ExitCode==0&&!string.IsNullOrWhiteSpace(token)?token:null;}catch{return null;}} static readonly System.Net.Http.HttpClient ArtifactHttp=new(){Timeout=TimeSpan.FromMinutes(10)}; async Task DownloadArtifactZip(PreviewVersion version,string token,string destZip,Action<double?> onProgress){if(string.IsNullOrWhiteSpace(version.DownloadUrl))throw new InvalidOperationException("Missing GitHub Actions artifact download URL.");using var req=new System.Net.Http.HttpRequestMessage(System.Net.Http.HttpMethod.Get,version.DownloadUrl);req.Headers.Authorization=new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer",token);req.Headers.UserAgent.ParseAdd("OpenMediaPlayer");using var res=await ArtifactHttp.SendAsync(req,System.Net.Http.HttpCompletionOption.ResponseHeadersRead);res.EnsureSuccessStatusCode();long? total=res.Content.Headers.ContentLength;long read=0;var buf=new byte[81920];await using var input=await res.Content.ReadAsStreamAsync();await using var output=File.Create(destZip);int n;while((n=await input.ReadAsync(buf))>0){await output.WriteAsync(buf.AsMemory(0,n));read+=n;onProgress(total is >0?(double)read/total.Value*100.0:null);}} void ShowVersionPicker(){
  var win=new Window{Title=I18n.T("Updates"),Owner=this,Width=620,Height=400,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=panel,Foreground=ink};
  var dock=new DockPanel{Margin=new Thickness(12)};win.Content=dock;
  var top=new StackPanel();DockPanel.SetDock(top,Dock.Top);dock.Children.Add(top);
  string version=System.Reflection.Assembly.GetExecutingAssembly().GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute),false).OfType<System.Reflection.AssemblyInformationalVersionAttribute>().FirstOrDefault()?.InformationalVersion??"Unknown";
  top.Children.Add(new TextBlock{Text=I18n.T("Current version")+": "+version,TextWrapping=TextWrapping.Wrap});
  var note=new TextBlock{TextWrapping=TextWrapping.Wrap,Margin=new Thickness(5)};top.Children.Add(note);var progress=new ProgressBar{Height=6,Margin=new Thickness(5,0,5,5),Minimum=0,Maximum=100,Visibility=Visibility.Collapsed};top.Children.Add(progress);
  var buttons=new WrapPanel();DockPanel.SetDock(buttons,Dock.Bottom);dock.Children.Add(buttons);var list=new ListBox{DisplayMemberPath="Label"};dock.Children.Add(list);
  bool busy=false;
  async Task Check(){if(busy)return;busy=true;buttons.IsEnabled=false;note.Text=I18n.T("Check for updates");try{var versions=await AvailableVersions();list.ItemsSource=versions;list.SelectedIndex=versions.Count>0?0:-1;note.Text=versions.Count>0?I18n.T("Download the original artifact ZIP, then install it here. GitHub login may be required."):I18n.T("No verified Windows previews found");}catch(Exception e){note.Text=e.Message;}finally{busy=false;buttons.IsEnabled=true;}}
  buttons.Children.Add(B("Check for updates",async()=>await Check()));
  buttons.Children.Add(B("Download selected version",()=>{if(list.SelectedItem is PreviewVersion selected)OpenExternalUrl("https://github.com/trisanghy/open-media-player/actions/runs/"+selected.RunId,msg=>note.Text=msg);}));
  buttons.Children.Add(B("Install selected version",async()=>{if(busy||list.SelectedItem is not PreviewVersion selected)return;string? zipPath=null;bool isTemp=false;busy=true;buttons.IsEnabled=false;
   try{var token=TryReadGhToken();if(!string.IsNullOrWhiteSpace(token)){zipPath=Path.Combine(Path.GetTempPath(),$"omp-ci-{Guid.NewGuid():N}.zip");isTemp=true;progress.IsIndeterminate=true;progress.Value=0;progress.Visibility=Visibility.Visible;note.Text=I18n.Language=="vi"?"Đang tải bản xem trước…":"Downloading preview…";try{await DownloadArtifactZip(selected,token,zipPath,pct=>Dispatcher.BeginInvoke(()=>{if(pct is double v){progress.IsIndeterminate=false;progress.Value=v;}else progress.IsIndeterminate=true;}));}catch(System.Net.Http.HttpRequestException ex) when(ex.StatusCode is System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden){try{File.Delete(zipPath);}catch{}zipPath=null;isTemp=false;note.Text=I18n.Language=="vi"?"Tải tự động bị từ chối (401/403). Vui lòng chọn tệp ZIP đã tải thủ công.":"Auto-download denied (401/403). Please select the downloaded ZIP file manually.";}}else{note.Text=I18n.Language=="vi"?"Không tìm thấy token gh. Vui lòng chọn tệp ZIP đã tải thủ công.":"No gh token found. Please select the downloaded ZIP file manually.";}if(zipPath==null){progress.Visibility=Visibility.Collapsed;var picker=new OpenFileDialog{Filter="GitHub Actions artifact|*.zip"};if(picker.ShowDialog(win)!=true)return;zipPath=picker.FileName;}progress.Visibility=Visibility.Collapsed;note.Text=I18n.T("Verifying update…");var exe=await StageVersion(selected,zipPath);if(PopupTheme.Show(win,I18n.T("Open selected version and close this app?"),I18n.T("Updates"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;SaveProgress();var psi=new ProcessStartInfo(exe){WorkingDirectory=Path.GetDirectoryName(exe)!,UseShellExecute=false,CreateNoWindow=true,WindowStyle=ProcessWindowStyle.Hidden};if(Path.GetFileName(exe).Contains("setup",StringComparison.OrdinalIgnoreCase))psi.Arguments="/VERYSILENT /SUPPRESSMSGBOXES /NORESTART";Process.Start(psi);win.Close();Close();}
   catch(Exception e){note.Text=e.Message;}finally{progress.Visibility=Visibility.Collapsed;if(isTemp&&zipPath!=null)try{File.Delete(zipPath);}catch{}busy=false;buttons.IsEnabled=true;}
  }));
  win.Loaded+=async(_,_)=>await Check();win.ShowDialog();
 }
 readonly Queue<string> debugEvents=new();
 DateTime debugSampleAt=DateTime.MinValue;
 static void SmokeTrace(string message){
  if(Environment.GetEnvironmentVariable("CI")!="true"||Environment.GetEnvironmentVariable("OMP_SMOKE_TRACE") is not string path)return;
  try{File.AppendAllText(path,DateTime.UtcNow.ToString("O")+" "+message+Environment.NewLine);}catch(IOException ex){Console.Error.WriteLine(ex.Message);}catch(UnauthorizedAccessException ex){Console.Error.WriteLine(ex.Message);}
 }
 void DebugEvent(string message){if(!prefs.DebugEnabled)return;debugEvents.Enqueue(DateTime.UtcNow.ToString("O")+" "+message);while(debugEvents.Count>600)debugEvents.Dequeue();}
 string DebugVideoState(){
  return $"kind={current?.Kind??"none"} state={player.State} playing={player.IsPlaying} time={player.Time}/{player.Length} outputs={player.VoutCount} seekable={player.IsSeekable} mainVideo={video.ActualWidth:F0}x{video.ActualHeight:F0} visible={video.IsVisible} mainAttached={video.MediaPlayer==player} pip={pipWindow!=null} browser={browserOpen} fullscreen={videoFocus} dpi={VisualTreeHelper.GetDpi(this).DpiScaleX:F2}";
 }
 void SampleDebug(){if(!prefs.DebugEnabled||current==null||current.Kind!="Videos"&&current.Kind!="IPTV / Streams"||(DateTime.UtcNow-debugSampleAt).TotalSeconds<1)return;debugSampleAt=DateTime.UtcNow;DebugEvent(DebugVideoState());}
 void ShowDebug(){
  var box=new TextBox{IsReadOnly=true,AcceptsReturn=true,TextWrapping=TextWrapping.NoWrap,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Auto,Height=360,FontFamily=new FontFamily("Consolas"),FontSize=11};
  string Report()=>BuildDebugReport();
  var panel=new StackPanel{Width=560};var buttons=new StackPanel{Orientation=Orientation.Horizontal};
  buttons.Children.Add(B("Refresh log",()=>box.Text=Report()));
  buttons.Children.Add(B("Copy debug log",()=>{box.Text=Report();try{System.Windows.Clipboard.SetText(box.Text);}catch(Exception ex){status.Text=ex.Message;}}));
  var enabled=new CheckBox{Content=I18n.T("Enable debug logging"),IsChecked=prefs.DebugEnabled,Margin=new Thickness(6)};
  void UpdateDebug(){prefs.DebugEnabled=enabled.IsChecked==true;prefs.Save();if(!prefs.DebugEnabled){debugEvents.Clear();box.Clear();}else box.Text=Report();buttons.IsEnabled=prefs.DebugEnabled;}
  enabled.Checked+=(_,_)=>UpdateDebug();enabled.Unchecked+=(_,_)=>UpdateDebug();
  panel.Children.Add(enabled);panel.Children.Add(buttons);panel.Children.Add(box);UpdateDebug();Dialog("Debug",panel);
 }
 Button? recommendationControl;
 void ShowRecommendationPanel(){
  var win=new Window{Title=I18n.T("What to watch today?"),Owner=this,Width=420,Height=520,Background=surface,Foreground=ink,WindowStartupLocation=WindowStartupLocation.CenterOwner};
  var dock=new DockPanel{Margin=new Thickness(12)};win.Content=dock;
  var header=new StackPanel();DockPanel.SetDock(header,Dock.Top);dock.Children.Add(header);
  var title=new DockPanel();var reload=IconButton("refresh","More recommendations",()=>{});DockPanel.SetDock(reload,Dock.Right);title.Children.Add(reload);title.Children.Add(new TextBlock{Text=I18n.T("What to watch today?"),FontSize=17,FontWeight=FontWeights.SemiBold,Foreground=ink,VerticalAlignment=VerticalAlignment.Center});header.Children.Add(title);
  header.Children.Add(new TextBlock{Text=I18n.T("Local Bayesian model. History and preferences stay on this device; no data is shared."),Foreground=mutedInk,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,4,0,8)});
  var filters=new WrapPanel();header.Children.Add(filters);var results=new StackPanel();var scroll=new ScrollViewer{Content=results,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};ThinScroll(scroll);dock.Children.Add(scroll);
  string kind="All media";var excluded=new HashSet<string>();List<Entry> displayed=new();
  void Fill(bool rotate){
   if(rotate)excluded.UnionWith(displayed.Select(e=>e.Location));else excluded.Clear();
   var candidates=library.Concat(queue).Concat(EnabledSources().SelectMany(x=>x.Entries)).DistinctBy(e=>e.Location).Where(e=>e.Kind!="Playlists"&&MediaVisible(e)&&(e.Kind!="IPTV / Streams"||SourceAccepted(e))&&(!e.Uri.IsFile||File.Exists(e.Uri.LocalPath))).ToList();
   var scores=RecommendationScores(candidates);var recent=history.Concat(prefs.History).Take(4).Select(e=>e.Location).ToHashSet();
   var ranked=candidates.Where(e=>e.Location!=current?.Location&&(kind=="All media"||e.Kind==kind)).OrderByDescending(e=>scores.GetValueOrDefault(e.Location)*(recent.Contains(e.Location)?.42:1)).ThenBy(e=>e.Location,StringComparer.Ordinal).ToList();
   displayed=ranked.Where(e=>!excluded.Contains(e.Location)).Take(12).ToList();if(displayed.Count==0&&excluded.Count>0){excluded.Clear();displayed=ranked.Take(12).ToList();}
   results.Children.Clear();if(displayed.Count==0){results.Children.Add(new TextBlock{Text=I18n.T("No recommendations yet. Add media to your library."),TextWrapping=TextWrapping.Wrap,Foreground=mutedInk,Margin=new Thickness(4,12,4,0)});return;}
   foreach(var item in displayed){
    var button=B("",()=>{var context=displayed.Where(e=>e.Kind==item.Kind).ToList();win.Close();search.Clear();SetPlaybackList(context,item);Enqueue(new[]{item});Play(item);});
    var row=new DockPanel();var glyph=Glyph(item.Kind=="Music"?"music":item.Kind=="Photos"?"photo":item.Kind=="Videos"?"film":"tv",accent,20);glyph.Margin=new Thickness(0,0,10,0);DockPanel.SetDock(glyph,Dock.Left);row.Children.Add(glyph);
    var play=Glyph("play",accent,17);DockPanel.SetDock(play,Dock.Right);row.Children.Add(play);var labels=new StackPanel();labels.Children.Add(new TextBlock{Text=SongTitle(item),TextTrimming=TextTrimming.CharacterEllipsis,Foreground=ink});labels.Children.Add(new TextBlock{Text=I18n.T(prefs.Favorites.Contains(item.Location)?"Favorites":item.Kind),Foreground=mutedInk,FontSize=11});row.Children.Add(labels);
    button.Content=row;button.HorizontalContentAlignment=HorizontalAlignment.Stretch;button.Background=panel;button.Margin=new Thickness(0,2,0,2);results.Children.Add(button);
   }
  }
  foreach(var key in new[]{"All media","Videos","Music","Photos","IPTV / Streams"}){string selected=key;var b=B(key,()=>{kind=selected;Fill(false);});b.MinHeight=26;b.Padding=new Thickness(7,3,7,3);b.Margin=new Thickness(2);filters.Children.Add(b);}
  reload.Click+=(_,_)=>Fill(true);Fill(false);win.ShowDialog();
 }
 System.Windows.Controls.StackPanel TrisanghyCredits(){
  bool vi=I18n.T("Settings")=="Cài đặt";
  string T(string v,string e)=>vi?v:e;
  var root=new StackPanel{Margin=new Thickness(0,10,0,0)};
  var stack=new StackPanel{Visibility=Visibility.Collapsed};
  Button Header(string title,StackPanel content,Action? onOpen=null){
   var arrow=new ContentControl{Content=Glyph("chevronRight",mutedInk,14,1.8),VerticalAlignment=VerticalAlignment.Center};
   var text=new TextBlock{Text=title,FontWeight=FontWeights.SemiBold,VerticalAlignment=VerticalAlignment.Center};
   var row=new DockPanel{LastChildFill=true};DockPanel.SetDock(arrow,Dock.Right);row.Children.Add(arrow);row.Children.Add(text);
   var btn=new Button{Content=row,HorizontalAlignment=HorizontalAlignment.Stretch,HorizontalContentAlignment=HorizontalAlignment.Stretch,Padding=new Thickness(12,10,12,10),Margin=new Thickness(0,4,0,4),Background=buttonFill,Foreground=ink,BorderThickness=new Thickness(0),Cursor=System.Windows.Input.Cursors.Hand};
   StyleButton(btn);
   content.IsVisibleChanged+=(_,_)=>arrow.Content=Glyph(content.Visibility==Visibility.Visible?"chevronDown":"chevronRight",mutedInk,14,1.8);
   btn.Click+=(_,_)=>{bool open=content.Visibility!=Visibility.Visible;if(open)onOpen?.Invoke();content.Visibility=open?Visibility.Visible:Visibility.Collapsed;};
   return btn;
  }
  void Link(StackPanel parent,string title,string url){parent.Children.Add(B(title,()=>{OpenExternalUrl(url,msg=>status.Text=msg);}));}
  root.Children.Add(Header(T("Credits & Khám phá ứng dụng","Credits & Discover apps"),stack));root.Children.Add(stack);
  stack.Children.Add(new TextBlock{Text="Developed by Trisanghy",Foreground=mutedInk,Margin=new Thickness(0,4,0,4)});
  Link(stack,"GitHub","https://github.com/trisanghy");Link(stack,T("Trang chủ","Homepage"),"https://trisanghy.github.io/");
  var apps=new (string Name,string Repo,string Vi,string En,string? Mac,string? Win,string MacArch,string? WinArch)[]{
   ("Open Media Player","open-media-player","Trình phát nhạc và quản lý thư viện","Media player and library","/bin/bash -c 'set -e; p=$(mktemp); trap \"rm -f \\\"$p\\\"\" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-media-player/main/open-media-player/install-mac-stable.sh -o \"$p\"; /bin/bash \"$p\"'","powershell.exe -NoProfile -Command \"& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/main/open-media-player/install-windows-stable.ps1').Content))\"","Apple Silicon","x64"),
   ("Open IPTV Pro","open-iptv-pro","Xem truyền hình trực tuyến","Online television","/bin/bash -c 'set -e; p=$(mktemp); trap \"rm -f \\\"$p\\\"\" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-iptv-pro/main/scripts/install-mac-stable.sh -o \"$p\"; /bin/bash \"$p\" electron'","powershell.exe -NoProfile -Command \"& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-iptv-pro/main/scripts/install-windows-stable.ps1').Content)) -Edition electron\"","Apple Silicon / Intel","x64"),
   ("Keep Screen On","keep-screen-on-apps-schedule","Quản lý màn hình và lịch trình","Screen and schedule management","/bin/bash -c 'set -e; p=$(mktemp); trap \"rm -f \\\"$p\\\"\" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/keep-screen-on-apps-schedule/main/scripts/INSTALL_MAC_STABLE.sh -o \"$p\"; /bin/bash \"$p\"'","powershell.exe -NoProfile -Command \"& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/keep-screen-on-apps-schedule/main/scripts/INSTALL_WINDOWS_STABLE.ps1').Content))\"","Apple Silicon / Intel","x64 / ARM64"),
   ("UE BOOM Control","ue-boom-control","Quản lý và điều khiển loa","Speaker control","/bin/bash -c 'set -e; p=$(mktemp); trap \"rm -f \\\"$p\\\"\" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/ue-boom-control/main/ue-boom-control/scripts/install-mac-stable.sh -o \"$p\"; /bin/bash \"$p\"'",null,"Apple Silicon",null),
   ("Open Clipboard Pro","open-clipboard-pro","Lịch sử và đồng bộ clipboard","Clipboard history and sync","/bin/bash -c 'set -e; p=$(mktemp); trap \"rm -f \\\"$p\\\"\" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-clipboard-pro/main/install/macos.sh -o \"$p\"; /bin/bash \"$p\" --stable'","powershell.exe -NoProfile -Command \"& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-clipboard-pro/main/install/windows.ps1').Content))\"","Apple Silicon / Intel","x64 / x86")
  };
  var rows=new List<StackPanel>();
  var homes=new Dictionary<string,string>{{"open-media-player","/#du-an"},{"open-iptv-pro","/projects/open-iptv-pro/"},{"keep-screen-on-apps-schedule","/projects/open-awake/"},{"ue-boom-control","/ue/"},{"open-clipboard-pro","/projects/open-clipboard-pro/"}};
  foreach(var app in apps){
   var detail=new StackPanel{Margin=new Thickness(12,4,0,6),Visibility=Visibility.Collapsed};
   rows.Add(detail);
   stack.Children.Add(Header(app.Name,detail,()=>{foreach(var other in rows)if(other!=detail)other.Visibility=Visibility.Collapsed;}));
   stack.Children.Add(detail);
   detail.Children.Add(new TextBlock{Text=T(app.Vi,app.En),Foreground=mutedInk,FontSize=11});
   Link(detail,"GitHub","https://github.com/trisanghy/"+app.Repo);
   Link(detail,T("Trang chủ","Homepage"),"https://trisanghy.github.io"+homes[app.Repo]);
   Link(detail,"GitHub Releases","https://github.com/trisanghy/"+app.Repo+"/releases");
   void Add(string platform,string? arch,string? command){
    detail.Children.Add(new TextBlock{Text=platform+" · Stable"+(arch==null?"":" · "+arch),FontWeight=FontWeights.SemiBold,Margin=new Thickness(0,5,0,2)});
    if(command==null){detail.Children.Add(new TextBlock{Text=T("Chưa phát hành trên nền tảng này","Not released on this platform"),Foreground=mutedInk});return;}
    var copy=B(T("Sao chép lệnh","Copy command"),()=>{});copy.Click+=(_,_)=>{try{System.Windows.Clipboard.SetText(command);copy.Content=T("Đã sao chép","Copied");}catch{copy.Content=T("Sao chép thất bại","Copy failed");}};detail.Children.Add(copy);
    detail.Children.Add(new TextBlock{Text=platform=="macOS"?T("1. Nhấn ⌘ + Space, tìm và mở Terminal. 2. Sao chép lệnh, dán bằng ⌘ + V rồi nhấn Return. 3. Làm theo thông báo cài đặt.","1. Open Terminal via ⌘ + Space. 2. Copy the command, paste with ⌘ + V and press Return. 3. Follow the installation prompts."):T("1. Mở Start, tìm và mở Windows PowerShell. 2. Sao chép lệnh, dán bằng Ctrl + V rồi nhấn Enter. 3. Làm theo thông báo cài đặt.","1. Open Start and search for Windows PowerShell. 2. Copy the command, paste with Ctrl + V and press Enter. 3. Follow the installation prompts."),Foreground=mutedInk,TextWrapping=TextWrapping.Wrap,FontSize=11,Margin=new Thickness(0,2,0,8)});
   }
   Add("macOS",app.MacArch,app.Mac);Add("Windows",app.WinArch,app.Win);
  }
  stack.IsVisibleChanged+=(_,_)=>{if(stack.Visibility==Visibility.Collapsed)foreach(var row in rows)row.Visibility=Visibility.Collapsed;};
  return root;
 }
 string? originalSubtitle;
 void SubtitleStyle(){
  var pane=new StackPanel{Width=300};
  var font=new ComboBox{ItemsSource=new[]{"Segoe UI","Arial","Tahoma","Georgia","Consolas"},SelectedItem=prefs.SubtitleFont};pane.Children.Add(new TextBlock{Text=I18n.T("Font")});pane.Children.Add(font);
  var size=new Slider{Minimum=16,Maximum=72,Value=Math.Clamp(prefs.SubtitleSize,16,72),TickFrequency=1,IsSnapToTickEnabled=true};var sizeLabel=new TextBlock{Text=size.Value.ToString("0")};size.ValueChanged+=(_,_)=>sizeLabel.Text=size.Value.ToString("0");pane.Children.Add(sizeLabel);pane.Children.Add(size);
  var color=new TextBox{Text=prefs.SubtitleColor,ToolTip="#RRGGBB",MaxLength=7};pane.Children.Add(new TextBlock{Text=I18n.T("Color")});pane.Children.Add(color);
  var bg=new CheckBox{Content=I18n.T("Subtitle background"),IsChecked=prefs.SubtitleBackground,Foreground=ink};pane.Children.Add(bg);
  pane.Children.Add(new TextBlock{Text=I18n.T("Style applies to external SRT subtitles."),TextWrapping=TextWrapping.Wrap});
  if(!Dialog("Subtitle style",pane))return;
  if(!System.Text.RegularExpressions.Regex.IsMatch(color.Text,@"^#[0-9a-fA-F]{6}$")){status.Text="Invalid color";return;}
  prefs.SubtitleFont=font.SelectedItem as string??"Segoe UI";prefs.SubtitleSize=(int)size.Value;prefs.SubtitleColor=color.Text;prefs.SubtitleBackground=bg.IsChecked==true;prefs.Save();
  if(originalSubtitle!=null&&File.Exists(originalSubtitle))Attach(originalSubtitle);
 }
 static string StyledSrt(string text,string font,int size,string color,bool background){
  var rgb=color.TrimStart('#');if(!System.Text.RegularExpressions.Regex.IsMatch(rgb,@"^[0-9a-fA-F]{6}$"))rgb="FFFFFF";
  string primary="&H00"+rgb.Substring(4,2)+rgb.Substring(2,2)+rgb.Substring(0,2);
  font=font.Replace(",","").Replace("\r","").Replace("\n","");
  var ass=new StringBuilder();
  ass.AppendLine("[Script Info]\nScriptType: v4.00+\nPlayResX: 1920\nPlayResY: 1080\nWrapStyle: 0\nScaledBorderAndShadow: yes\n\n[V4+ Styles]");
  ass.AppendLine("Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding");
  ass.AppendLine($"Style: Default,{font},{Math.Clamp(size,16,72)},{primary},&H00FFFFFF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,{(background?3:1)},2,1,2,30,30,30,1");
  ass.AppendLine("\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text");
  string Stamp(string stamp){var p=stamp.Replace(',',':').Replace('.',':').Split(':');return p.Length==4&&int.TryParse(p[0],out int h)&&int.TryParse(p[1],out int min)&&int.TryParse(p[2],out int sec)&&int.TryParse(p[3],out int ms)?$"{h}:{min:00}:{sec:00}.{ms/10:00}":"0:00:00.00";}
  foreach(var block in System.Text.RegularExpressions.Regex.Split(text.Replace("\r\n","\n").Replace("\r","\n").Trim(),@"\n\s*\n")){
   var lines=block.Split('\n');int index=Array.FindIndex(lines,line=>line.Contains("-->"));if(index<0||index+1>=lines.Length)continue;
   var range=System.Text.RegularExpressions.Regex.Match(lines[index],@"(\d{1,3}:\d{2}:\d{2}[,.]\d{3})\s*-->\s*(\d{1,3}:\d{2}:\d{2}[,.]\d{3})");if(!range.Success)continue;
   var body=string.Join(@"\N",lines.Skip(index+1).Select(line=>line.Replace("\\","＼").Replace("{","｛").Replace("}","｝")));body=System.Text.RegularExpressions.Regex.Replace(body,@"</?(?:i|b|u|font)(?:\s[^>]*)?>","",System.Text.RegularExpressions.RegexOptions.IgnoreCase);
   ass.AppendLine($"Dialogue: 0,{Stamp(range.Groups[1].Value)},{Stamp(range.Groups[2].Value)},Default,,0,0,0,,{body}");
  }
  return ass.ToString();
 }
 void Attach(string path){
  if(current?.Kind!="Videos")return;autoSubtitleAttempted=true;originalSubtitle=path;string actual=path;
  if(Path.GetExtension(path).Equals(".srt",StringComparison.OrdinalIgnoreCase))try{
   // Only generate a derived file when a non-default style is selected.
   if(prefs.SubtitleFont!="Segoe UI"||prefs.SubtitleSize!=36||prefs.SubtitleColor!="#FFFFFF"||prefs.SubtitleBackground){
    actual=Path.Combine(Path.GetTempPath(),"omp-style-"+Guid.NewGuid()+".ass");File.WriteAllText(actual,StyledSrt(File.ReadAllText(path),prefs.SubtitleFont,prefs.SubtitleSize,prefs.SubtitleColor,prefs.SubtitleBackground));temps.Add(actual);
   }
  }catch{actual=path;}
  if(player.AddSlave(MediaSlaveType.Subtitle,new Uri(Path.GetFullPath(actual)).AbsoluteUri,true)){localSubtitleLoaded=true;ApplySubtitleTiming();status.Text=I18n.T("Subtitle loaded: ")+Path.GetFileName(path);}else status.Text=I18n.T("Subtitle rejected");
 }
 void ImportSubtitle(){if(current?.Kind!="Videos")return;var f=new OpenFileDialog{Filter=I18n.T("Subtitles")+"|*.srt;*.ass;*.ssa;*.vtt;*.sub"};if(f.ShowDialog()==true)Attach(f.FileName);}
 async Task FindSubtitles(Entry item,string query,string language){
  if(!prefs.Online)return;
  subtitles?.Cancel();subtitles=new();var token=subtitles.Token;var found=new List<Subtitle>();
  var (defaultTitle,defaultYear)=Library.TitleYear(item.Uri);var title=string.IsNullOrWhiteSpace(query)?defaultTitle:query.Trim();var year=title==defaultTitle?defaultYear:null;
  if(subKey.Length>0)try{
   var q=new List<(string,string)>{("query",title),("languages",language),("order_by","download_count"),("order_direction","desc")};
   if(year!=null)q.Add(("year",year));
   using var data=await Providers.Json(Providers.Query("https://api.opensubtitles.com/api/v1/subtitles",q.ToArray()),token,SubHeaders());
   foreach(var row in data.RootElement.GetProperty("data").EnumerateArray()){var attr=row.GetProperty("attributes");foreach(var file in attr.GetProperty("files").EnumerateArray())found.Add(new Subtitle(file.Number("file_id"),file.Text("file_name"),attr.Text("language"),attr.Text("release"),attr.Number("download_count")));}
  }catch(Exception ex){if(!token.IsCancellationRequested)DebugEvent("OpenSubtitles: "+ex.GetType().Name);}
  try{
   if(found.Count==0&&subdlKey.Length>0&&!token.IsCancellationRequested)try{found.AddRange(await SubdlSearch.Search(item,title,year,language,subdlKey,token));}catch(Exception ex){if(!token.IsCancellationRequested)DebugEvent("SubDL: "+ex.GetType().Name);}
   if(found.Count==0&&!token.IsCancellationRequested&&!string.IsNullOrWhiteSpace(title))found.AddRange(await GuestSubtitles.Search(item,title,year,language,token));
   if(token.IsCancellationRequested||current?.Location!=item.Location)return;
   onlineSubtitleResults.Clear();onlineSubtitleResults.AddRange(found.DistinctBy(x=>x.Id));status.Text=L("Subtitle versions found: ","Số bản phụ đề: ")+onlineSubtitleResults.Count;
  }catch(Exception ex){if(!token.IsCancellationRequested&&current?.Location==item.Location)status.Text=I18n.T("Subtitles")+": "+ex.Message;}
 }
 void SubtitleWindow(){if(current?.Kind!="Videos"){status.Text=I18n.T("Open a movie first");return;}var item=current;var w=new Window{Title=I18n.T("Subtitles"),Owner=this,Width=690,Height=500,Background=surface,Foreground=ink,WindowStartupLocation=WindowStartupLocation.CenterOwner};var p=new DockPanel{Margin=new Thickness(14)};w.Content=p;var top=new WrapPanel();DockPanel.SetDock(top,Dock.Top);p.Children.Add(top);var languages=new ComboBox{Width=95,ItemsSource=new[]{"vi","en","zh-cn","ja","ko","th","fr","de","es","ru","id","ms"},SelectedItem=prefs.Language};top.Children.Add(languages);var titleInput=new TextBox{Width=220,Text=Library.TitleYear(item.Uri).Title,Margin=new Thickness(4)};titleInput.ToolTip=I18n.T("Search subtitles by title");top.Children.Add(titleInput);var results=new ListBox{Background=panel,Foreground=ink};var note=new TextBlock{Text=I18n.T("Local subtitle files and online versions"),TextWrapping=TextWrapping.Wrap,Margin=new Thickness(5)};DockPanel.SetDock(note,Dock.Bottom);p.Children.Add(note);
  void Populate(){results.Items.Clear();var embedded=player.SpuDescription;if(embedded!=null){foreach(var track in embedded){if(track.Id<0)continue;string label=L("Embedded: ","Nhúng: ")+(string.IsNullOrWhiteSpace(track.Name)?$"Track {track.Id}":track.Name);var row=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};if(player.Spu==track.Id){var check=Glyph("check",accent,13,2.0);check.Margin=new Thickness(0,0,6,0);row.Children.Add(check);}row.Children.Add(new TextBlock{Text=label,VerticalAlignment=VerticalAlignment.Center});results.Items.Add(new ListBoxItem{Content=row,Tag=(int)track.Id});}}foreach(var local in Library.Sidecars(item.Uri,".srt",".ass",".ssa",".vtt",".sub"))results.Items.Add(new ListBoxItem{Content=Path.GetFileName(local),Tag=local});foreach(var sub in onlineSubtitleResults)results.Items.Add(new ListBoxItem{Content=$"{sub.Name} · {sub.Language} · {sub.Release} · {I18n.T("{0} downloads",sub.Downloads)}",Tag=sub});}
  Populate();
  top.Children.Add(B("Import subtitles",()=>{ImportSubtitle();Populate();}));
  top.Children.Add(B("Copy AI subtitle prompt",()=>{CopySubtitlePrompt(item,languages.SelectedItem as string??prefs.Language);note.Text=I18n.T("Prompt copied");}));
  top.Children.Add(B("Off",()=>{player.SetSpu(-1);Populate();}));
  top.Children.Add(B("Subtitle style",SubtitleStyle));
  var timingLabel=new TextBlock{Text=TimingText(subtitleOffset),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(5)};
  void ChangeTiming(double delta,bool reset=false){if(current?.Location!=item.Location)return;AdjustSubtitleTiming(delta,reset);timingLabel.Text=TimingText(subtitleOffset);}
  top.Children.Add(B("− 0.5s",()=>ChangeTiming(-.5)));
  top.Children.Add(timingLabel);
  top.Children.Add(B("+ 0.5s",()=>ChangeTiming(.5)));
  top.Children.Add(B("Reset",()=>ChangeTiming(0,true)));
  top.Children.Add(B("Find versions",async()=>{if(!prefs.Online){note.Text=L("Enable online metadata lookup in Settings.","Bật tra cứu thông tin trực tuyến trong Cài đặt.");return;}prefs.Language=languages.SelectedItem as string??"vi";prefs.Save();await FindSubtitles(item,titleInput.Text,prefs.Language);if(current?.Location==item.Location){Populate();note.Text=I18n.T("Select a version, then Use");}}));
  top.Children.Add(B("Use",async()=>{if(results.SelectedItem is not ListBoxItem selected||current?.Location!=item.Location)return;if(selected.Tag is int trackId){player.SetSpu(trackId);Populate();note.Text=L("Embedded subtitle track selected.","Đã chọn phụ đề nhúng.");return;}if(selected.Tag is string local){Attach(local);Populate();return;}if(selected.Tag is not Subtitle sub)return;subtitles?.Cancel();subtitles=new();var token=subtitles.Token;try{byte[] bytes;if(sub.GuestDocumentId!=null)bytes=await GuestSubtitles.Download(sub.GuestDocumentId,token);else if(sub.DirectUrl!=null)bytes=await SubdlSearch.Download(sub.DirectUrl,token);else{using var data=await Providers.Json("https://api.opensubtitles.com/api/v1/download",token,SubHeaders(),JsonSerializer.Serialize(new{file_id=sub.Id,sub_format="srt"}));var link=data.RootElement.Text("link");if(!Uri.TryCreate(link,UriKind.Absolute,out var u)||!(u.Host=="opensubtitles.com"||u.Host.EndsWith(".opensubtitles.com")))throw new InvalidDataException("Unexpected subtitle download host");bytes=await Providers.Bytes(link,token);}if(token.IsCancellationRequested||current?.Location!=item.Location)return;var path=Path.Combine(Path.GetTempPath(),"omp-"+Guid.NewGuid()+".srt");File.WriteAllBytes(path,bytes);temps.Add(path);Attach(path);note.Text=I18n.T("Loaded ")+sub.Name;}catch(Exception ex){if(!token.IsCancellationRequested)note.Text=ex.Message;}}));
  p.Children.Add(results);PopupTheme.Apply(w);w.ShowDialog();}
 Dictionary<string,string> SubHeaders(){var h=new Dictionary<string,string>{{"Api-Key",subKey},{"Accept","application/json"}};if(subToken.Length>0)h["Authorization"]="Bearer "+subToken;return h;}
}


static class LibraryDiskIndex {
 public record Fact(long Size,DateTime Modified);
 public record Snapshot(string[] Roots,string[] Excluded,List<Entry> Entries,Dictionary<string,Fact> Facts);
 static string FileName=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"OpenMediaPlayer","library-index-v2.json");
 public static Fact ReadFact(Entry e){try{var info=new FileInfo(e.Uri.LocalPath);return new(info.Length,info.LastWriteTimeUtc);}catch{return new(0,DateTime.MinValue);}}
 public static Snapshot? Load(string[] roots,string[] excluded){try{var p=FileName;if(new FileInfo(p).Length>32*1024*1024)return null;var s=JsonSerializer.Deserialize<Snapshot>(File.ReadAllText(p));return s!=null&&s.Roots.SequenceEqual(roots.OrderBy(x=>x))&&s.Excluded.SequenceEqual(excluded.OrderBy(x=>x))&&s.Entries.Count<=30000?s:null;}catch{return null;}}
 public static void Save(Snapshot s){try{var p=FileName;Directory.CreateDirectory(Path.GetDirectoryName(p)!);var tmp=p+"."+Guid.NewGuid().ToString("N");try{File.WriteAllText(tmp,JsonSerializer.Serialize(s));File.Move(tmp,p,true);}finally{if(File.Exists(tmp))File.Delete(tmp);}}catch{}}
}
static class MediaThumbnail {
 static readonly SemaphoreSlim gate=new(2);
 static readonly System.Collections.Concurrent.ConcurrentDictionary<string,(BitmapSource? image,double duration)> cache=new();
 static readonly System.Collections.Concurrent.ConcurrentQueue<string> order=new(); static readonly System.Collections.Concurrent.ConcurrentDictionary<string,BitmapSource> microCache=new(); static readonly System.Collections.Concurrent.ConcurrentQueue<string> microOrder=new(); static BitmapSource? DownscaleMicro(BitmapSource? src){if(src==null||src.PixelWidth<=160)return src;double s=160.0/src.PixelWidth;var tb=new TransformedBitmap(src,new ScaleTransform(s,s));tb.Freeze();return tb;} static BitmapSource? RememberMicro(string id,BitmapSource? src){var micro=DownscaleMicro(src);if(micro==null)return null;microCache[id]=micro;microOrder.Enqueue(id);while(microCache.Count>1600&&microOrder.TryDequeue(out var old))microCache.TryRemove(old,out _);return micro;}
 record DiskRecord(LibraryDiskIndex.Fact Facts,double Duration,byte[]? Jpeg,DateTime Created);
 static string DiskDir=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"OpenMediaPlayer","Thumbnails-v1");
 static string DiskFile(Entry item)=>Path.Combine(DiskDir,Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(item.Location)))+".json");
 public static void Invalidate(string id){cache.TryRemove(id,out _);microCache.TryRemove(id,out _);}
 public static void Remember(string id,BitmapSource art){cache.AddOrUpdate(id,(art,0),(_,old)=>(art,old.duration));order.Enqueue(id);while(cache.Count>600&&order.TryDequeue(out var old))cache.TryRemove(old,out _);RememberMicro(id,art);}
 public static void Prune(){try{if(!Directory.Exists(DiskDir))return;long bytes=0;foreach(var f in new DirectoryInfo(DiskDir).EnumerateFiles("*.json").OrderByDescending(f=>f.LastWriteTimeUtc)){bytes+=f.Length;if(bytes>512L*1024*1024||f.LastWriteTimeUtc<DateTime.UtcNow.AddDays(-45))try{f.Delete();}catch{}}}catch{}}
 static (BitmapSource? image,double duration) ReadCached(Entry item){
  var fact=LibraryDiskIndex.ReadFact(item);var path=DiskFile(item);
  try{if(File.Exists(path)&&new FileInfo(path).Length<2*1024*1024){var r=JsonSerializer.Deserialize<DiskRecord>(File.ReadAllText(path));if(r!=null&&r.Facts==fact&&r.Created>DateTime.UtcNow.AddDays(r.Jpeg==null?-1:-30)){BitmapSource? art=null;if(r.Jpeg!=null){using var stream=new MemoryStream(r.Jpeg);var image=new BitmapImage();image.BeginInit();image.StreamSource=stream;image.CacheOption=BitmapCacheOption.OnLoad;image.DecodePixelWidth=512;image.EndInit();image.Freeze();art=image;}if(item.Kind=="Music")art=SongArtwork.Load(item.Location)??art;return(art,r.Duration);}}}catch{}
  var result=Read(item);if(item.Kind=="Music")result.image=SongArtwork.Load(item.Location)??result.image;
  try{byte[]? bytes=null;if(result.image!=null){var enc=new JpegBitmapEncoder{QualityLevel=72};enc.Frames.Add(BitmapFrame.Create(result.image));using var stream=new MemoryStream();enc.Save(stream);bytes=stream.ToArray();}if(bytes==null||bytes.Length<1024*1024){Directory.CreateDirectory(DiskDir);var tmp=path+"."+Guid.NewGuid().ToString("N");try{File.WriteAllText(tmp,JsonSerializer.Serialize(new DiskRecord(fact,result.duration,bytes,DateTime.UtcNow)));File.Move(tmp,path,true);}finally{if(File.Exists(tmp))File.Delete(tmp);}}}catch{}
  return result;
 }
 public static BitmapSource? Cached(Entry item)=>cache.TryGetValue(item.Location,out var found)?found.image:null;
 public static bool TryCached(Entry item,out (BitmapSource? image,double duration) result)=>cache.TryGetValue(item.Location,out result); public static bool TryCachedMicro(Entry item,out BitmapSource? image)=>microCache.TryGetValue(item.Location,out image); public static async Task<(BitmapSource? image,double duration)> GetMicro(Entry item){if(microCache.TryGetValue(item.Location,out var micro))return(micro,cache.TryGetValue(item.Location,out var c)?c.duration:0);var res=await Get(item);if(res.image!=null)micro=RememberMicro(item.Location,res.image);return(micro??res.image,res.duration);}
 [StructLayout(LayoutKind.Sequential)] struct NativeSize{public int cx,cy;}
 [ComImport,Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
 interface IShellItemImageFactory{[PreserveSig]int GetImage(NativeSize size,uint flags,out IntPtr bitmap);}
 [DllImport("shell32.dll",CharSet=CharSet.Unicode,PreserveSig=true)]static extern int SHCreateItemFromParsingName(string path,IntPtr bind,ref Guid iid,[MarshalAs(UnmanagedType.Interface)]out IShellItemImageFactory factory);
 [DllImport("gdi32.dll")]static extern bool DeleteObject(IntPtr handle);
 public static async Task<(BitmapSource? image,double duration)> Get(Entry item){
  if(!item.Uri.IsFile)return(null,0);if(cache.TryGetValue(item.Location,out var found))return found;
  await gate.WaitAsync();try{
   if(cache.TryGetValue(item.Location,out found))return found;
   found=await Task.Run(()=>ReadCached(item));if(item.Kind=="Music"&&SongArtwork.Load(item.Location) is BitmapSource saved)found.image=saved;cache[item.Location]=found;order.Enqueue(item.Location);while(cache.Count>600&&order.TryDequeue(out var old))cache.TryRemove(old,out _);if(found.image!=null)RememberMicro(item.Location,found.image);return found;
  }finally{gate.Release();}
 }
 static (BitmapSource? image,double duration) Read(Entry item){
  BitmapSource? result=null;double duration=0;var path=item.Uri.LocalPath;
  try{
   if(item.Kind=="Photos"){var image=new BitmapImage();image.BeginInit();image.UriSource=item.Uri;image.DecodePixelWidth=320;image.CacheOption=BitmapCacheOption.OnLoad;image.EndInit();image.Freeze();result=image;}
   else if(item.Kind=="Videos"||item.Kind=="Music"){try{using var tag=TagLib.File.Create(path);duration=tag.Properties.Duration.TotalSeconds;if(item.Kind=="Music"&&tag.Tag.Pictures.Length>0){using var stream=new MemoryStream(tag.Tag.Pictures[0].Data.Data);var image=new BitmapImage();image.BeginInit();image.StreamSource=stream;image.DecodePixelWidth=320;image.CacheOption=BitmapCacheOption.OnLoad;image.EndInit();image.Freeze();result=image;}}catch{}}
   if(result==null&&(item.Kind=="Videos"||item.Kind=="Photos")){
    var iid=typeof(IShellItemImageFactory).GUID;
    if(SHCreateItemFromParsingName(path,IntPtr.Zero,ref iid,out var factory)==0){
     try{if(factory.GetImage(new NativeSize{cx=320,cy=180},8,out var bitmap)==0&&bitmap!=IntPtr.Zero){try{result=Imaging.CreateBitmapSourceFromHBitmap(bitmap,IntPtr.Zero,Int32Rect.Empty,BitmapSizeOptions.FromEmptyOptions());result.Freeze();}finally{DeleteObject(bitmap);}}}finally{Marshal.ReleaseComObject(factory);}
    }
   }
  }catch{}return(result,duration);
 }
}

static class SongArtwork {
 static string FileName(string id)=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"OpenMediaPlayer","SongArtwork",Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes(id)))+".png");
 static string ManualName(string id)=>FileName(id)+".manual.png";
 public static bool HasManual(string id)=>File.Exists(ManualName(id));
 public static string? EmbeddedSource(string id){var path=HasManual(id)?ManualName(id):FileName(id);return File.Exists(path)?path:null;}
 public static BitmapSource? Load(string id){try{var path=HasManual(id)?ManualName(id):FileName(id);if(!File.Exists(path))return null;using var stream=File.OpenRead(path);var image=new BitmapImage();image.BeginInit();image.CacheOption=BitmapCacheOption.OnLoad;image.DecodePixelWidth=512;image.StreamSource=stream;image.EndInit();image.Freeze();return image;}catch{return null;}}
 public static void Save(string id,BitmapSource art){if(!HasManual(id))SaveTo(FileName(id),art);}
 public static bool SaveManual(string id,BitmapSource art)=>SaveTo(ManualName(id),art);
 static bool SaveTo(string path,BitmapSource art){try{Directory.CreateDirectory(Path.GetDirectoryName(path)!);var tmp=path+"."+Guid.NewGuid().ToString("N");try{var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(art));using(var stream=File.Create(tmp))encoder.Save(stream);File.Move(tmp,path,true);}finally{if(File.Exists(tmp))File.Delete(tmp);}return true;}catch{return false;}}
}
static class OnlineCover {
 static readonly SemaphoreSlim gate=new(1);
 static readonly System.Collections.Concurrent.ConcurrentDictionary<string,BitmapSource> cache=new();
 static readonly System.Collections.Concurrent.ConcurrentDictionary<string,DateTime> misses=new();
 static int pending;
 static DateTime nextRequest=DateTime.MinValue;
 public static async Task<BitmapSource?> ForEntry(Entry e,CancellationToken token){
  if(!e.Uri.IsFile)return null;
  var tags=await Task.Run(()=>{string title=Path.GetFileNameWithoutExtension(e.Uri.LocalPath),artist="";try{using var tag=TagLib.File.Create(e.Uri.LocalPath);title=tag.Tag.Title??title;artist=string.Join(", ",tag.Tag.Performers);}catch{}return(title,artist);},token);
  return await Find(tags.title,tags.artist,e.Name,token);
 }
 public static async Task<BitmapSource?> Find(string title,string artist,string filename,CancellationToken token){
  if(Environment.GetEnvironmentVariable("CI")=="true")return null;
  var clean=LyricsLookup.Clean(string.IsNullOrWhiteSpace(title)?filename:title);var artistKey=LyricsLookup.Artist(artist);var key=LyricsLookup.Key(clean)+"|"+artistKey;
  if(clean.Length==0)return null;if(cache.TryGetValue(key,out var cached))return cached;if(misses.TryGetValue(key,out var miss)&&(DateTime.UtcNow-miss).TotalMinutes<30)return null;
  if(Interlocked.Increment(ref pending)>10){Interlocked.Decrement(ref pending);return null;}
  bool acquired=false;
  try{
   await gate.WaitAsync(token);acquired=true;if(cache.TryGetValue(key,out cached))return cached;
   var wait=nextRequest-DateTime.UtcNow;if(wait>TimeSpan.Zero)await Task.Delay(wait,token);nextRequest=DateTime.UtcNow.AddMilliseconds(1100);
   var candidateTitles=LyricsLookup.Titles(title,filename,artist);
   foreach(var alias in LyricsLookup.Aliases(artist).Take(3)){
    try{
     using var store=await Providers.Json(Providers.Query("https://itunes.apple.com/search",("term",clean+" "+alias),("country","VN"),("entity","song"),("limit","20")),token);
     var ranked=store.RootElement.GetProperty("results").EnumerateArray().Select(row=>(row,score:LyricsLookup.ArtworkScore(candidateTitles,artist,row.Text("trackName"),row.Text("artistName")))).Where(x=>x.score.HasValue).OrderByDescending(x=>x.score);
     foreach(var hit in ranked){
      var raw=hit.row.Text("artworkUrl100");if(!Uri.TryCreate(raw,UriKind.Absolute,out var art)||art.Scheme!="https"||!art.Host.EndsWith(".mzstatic.com",StringComparison.OrdinalIgnoreCase))continue;
      try{var bytes=await Providers.Bytes(raw.Replace("100x100bb","300x300bb"),token,cap:2*1024*1024);using var stream=new MemoryStream(bytes);var image=new BitmapImage();image.BeginInit();image.StreamSource=stream;image.DecodePixelWidth=320;image.CacheOption=BitmapCacheOption.OnLoad;image.EndInit();image.Freeze();cache[key]=image;return image;}catch when(!token.IsCancellationRequested){}
     }
    }catch when(!token.IsCancellationRequested){}
   }
   var q="recording:\""+clean.Replace("\"","")+"\"";if(artistKey.Length>0)q+=" AND artist:\""+artist.Replace("\"","")+"\"";
   using var data=await Providers.Json(Providers.Query("https://musicbrainz.org/ws/2/recording",("query",q),("fmt","json"),("limit","10")),token);
   var titles=LyricsLookup.Titles(title,filename,artist).Select(LyricsLookup.Key).ToHashSet();
   IEnumerable<string> Artists(JsonElement row)=>row.TryGetProperty("artist-credit",out var credits)?credits.EnumerateArray().Select(x=>LyricsLookup.Artist(x.TryGetProperty("artist",out var obj)?obj.Text("name"):x.Text("name"))):Array.Empty<string>();
   var matches=data.RootElement.GetProperty("recordings").EnumerateArray().Where(row=>row.Number("score")>=75&&(artistKey.Length==0?titles.Contains(LyricsLookup.Key(row.Text("title"))):Artists(row).Any(a=>LyricsLookup.ArtworkScore(titles,artist,row.Text("title"),a)!=null))).ToList();
   if(artistKey.Length==0&&matches.SelectMany(Artists).Distinct().Count()!=1)return null;
   var ids=new HashSet<string>();foreach(var row in matches){if(!row.TryGetProperty("releases",out var releases))continue;foreach(var release in releases.EnumerateArray()){
    var id=release.Text("id");if(ids.Count>=3||!Guid.TryParse(id,out _)||!ids.Add(id))continue;
    try{var bytes=await Providers.Bytes("https://coverartarchive.org/release/"+id+"/front-250",token,cap:2*1024*1024);using var stream=new MemoryStream(bytes);var image=new BitmapImage();image.BeginInit();image.StreamSource=stream;image.DecodePixelWidth=320;image.CacheOption=BitmapCacheOption.OnLoad;image.EndInit();image.Freeze();if(cache.Count>=300)cache.Clear();cache[key]=image;return image;}catch when(!token.IsCancellationRequested){}
   }}
   if(misses.Count>1000)misses.Clear();misses[key]=DateTime.UtcNow;return null;
  }catch when(!token.IsCancellationRequested){return null;}finally{if(acquired)gate.Release();Interlocked.Decrement(ref pending);}
 }
}
