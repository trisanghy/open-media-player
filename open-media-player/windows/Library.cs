using System.IO;
using System.Text.RegularExpressions;
using System.Text.Json;
using System.Net.Http;
namespace OpenMediaPlayer;
sealed class MediaHabit {
 public double Count{get;set;}
 public double Last{get;set;}
 public Dictionary<int,double> Hours{get;set;}=new();
}
record Entry(string Location,string Title,string Kind,string Group="",string? Logo=null) {
 public Uri Uri => new(Location);
 public string Name => string.IsNullOrWhiteSpace(Title) ? (Uri.IsFile?Path.GetFileName(Uri.LocalPath):Uri.Host) : Title;
 public static Entry From(Uri u,string title="",string group="",string? logo=null) => new(u.AbsoluteUri,title,KindOf(u),group,logo);
 public static Entry Local(Uri u){
  var e=From(u);
  if(e.Kind=="Playlists"&&u.IsFile){try{if(new FileInfo(u.LocalPath).Length<=25*1024*1024&&Library.Hls(File.ReadAllText(u.LocalPath)))return e with{Kind="IPTV / Streams"};}catch{}}
  return e;
 }
 public static string KindOf(Uri u) {
  if(!u.IsFile)return "IPTV / Streams";
  return Path.GetExtension(u.LocalPath).ToLowerInvariant() switch {
   ".mp4" or ".mkv" or ".mov" or ".avi" or ".webm" or ".m4v" or ".ts" or ".mpeg" or ".mpg" or ".wmv" or ".flv" or ".vob" or ".m2ts" or ".3gp" or ".iso"=>"Videos",
   ".mp3" or ".flac" or ".wav" or ".aac" or ".m4a" or ".ogg" or ".opus" or ".aiff" or ".wma" or ".alac" or ".ape" or ".mka" or ".aif" or ".mid" or ".wv" or ".tta" or ".tak" or ".aifc" or ".caf" or ".w64" or ".dsf" or ".dff" or ".thd" or ".oga"=>"Music",
   ".jpg" or ".jpeg" or ".png" or ".heic" or ".heif" or ".gif" or ".tiff" or ".bmp" or ".webp"=>"Photos",
   ".m3u" or ".m3u8"=>"Playlists",_=>"Other"};
 }
}
sealed class SavedCollection {
 public Guid Id{get;set;}=Guid.NewGuid();
 public string Name{get;set;}="";
 public List<Entry> Entries{get;set;}=new();
}
record Lyric(double Seconds,string Text);
record Subtitle(int Id,string Name,string Language,string Release,int Downloads,string? GuestDocumentId=null,string? DirectUrl=null);
enum RepeatMode{Off,All,One}
static class Library { static readonly System.Text.RegularExpressions.Regex LrcPrefixRegex = new(@"^\s*(\[\d{1,3}:\d{2}(?:\.\d{1,3})?\])+\s*", System.Text.RegularExpressions.RegexOptions.Compiled); static readonly System.Text.RegularExpressions.Regex LrcOffsetRegex = new(@"\[offset:([+-]?\d+)\]", System.Text.RegularExpressions.RegexOptions.Compiled); static readonly System.Text.RegularExpressions.Regex LrcTagRegex = new(@"\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\]", System.Text.RegularExpressions.RegexOptions.Compiled);
  public static List<Entry> ExternalFiles(IEnumerable<string> paths){
   var result=new List<Entry>();var seen=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
   foreach(var path in paths){try{
    var full=Path.GetFullPath(path);if(!File.Exists(full)||!seen.Add(full))continue;
    var entry=Entry.From(new Uri(full));if(entry.Kind!="Other")result.Add(entry);
   }catch(IOException){}catch(UnauthorizedAccessException){}catch(ArgumentException){}catch(NotSupportedException){}}
   return result;
  }
  public static List<Entry> ExternalSiblings(IEnumerable<Entry> selected){
   var originals=selected.Where(e=>e.Kind is "Photos" or "Music" or "Videos").ToList();
   var rows=new List<Entry>(originals);
   var folders=originals.Select(e=>Path.GetDirectoryName(e.Uri.LocalPath)).OfType<string>().Distinct(StringComparer.OrdinalIgnoreCase);
   foreach(var folder in folders){try{
    var options=new EnumerationOptions{RecurseSubdirectories=false,IgnoreInaccessible=true,AttributesToSkip=FileAttributes.Hidden|FileAttributes.System|FileAttributes.ReparsePoint};
    rows.AddRange(ExternalFiles(Directory.EnumerateFiles(folder,"*",options)).Where(e=>e.Kind is "Photos" or "Music" or "Videos"));
   }catch(IOException){}catch(UnauthorizedAccessException){}}
   return rows.DistinctBy(e=>e.Uri.LocalPath,StringComparer.OrdinalIgnoreCase).OrderBy(e=>e.Name,StringComparer.CurrentCultureIgnoreCase).ThenBy(e=>e.Location,StringComparer.OrdinalIgnoreCase).ToList();
  }
 public static List<Entry> SearchPlayback(IEnumerable<Entry> entries,Entry item){
  var rows=entries.Where(e=>e.Kind==item.Kind).DistinctBy(e=>e.Location).ToList();
  int index=rows.FindIndex(e=>e.Location==item.Location);
  return index<0?new[]{item}.Concat(rows).ToList():rows.Skip(index).Concat(rows.Take(index)).ToList();
 }
 public const string ExportCredit="Shared via Open Media Player by trisanghy";
 public const string LrcCredit="[by:Open Media Player by trisanghy]";
 public static bool IsExportCredit(string text){
  string line=LrcPrefixRegex.Replace(text,"").Trim();
  return line==ExportCredit||line==LrcCredit||line=="Shared via Open Media Player — https://trisanghy.github.io/"||line=="[by:Open Media Player — https://trisanghy.github.io/]"||line=="credit: Open Media Player by trisanghy";
 }
 public static string WithoutExportCredit(string text){
  var lines=text.Replace("\r\n","\n").Replace("\r","\n").Split('\n').Where(l=>!IsExportCredit(l)).ToList();
  while(lines.Count>0&&string.IsNullOrWhiteSpace(lines[^1]))lines.RemoveAt(lines.Count-1);
  return string.Join("\n",lines);
 }
 public static string CreditedLyrics(string text,bool timed,double duration=0){
  string clean=WithoutExportCredit(text);
  if(clean.Length==0)return "";
  if(!timed)return clean+"\n\n"+ExportCredit+"\n";
  var rows=Lrc(clean);var last=rows.LastOrDefault(l=>!string.IsNullOrEmpty(l.Text));
  if(!double.IsFinite(duration)||duration<=1||last==null)return clean+"\n";
  double end=Math.Floor((duration-1)*100)/100,nominal=Math.Floor((duration-5)*100)/100;
  // The final blank in a previously exported LRC clears our credit, not the vocals.
  var prior=Lrc(text);var priorCredit=prior.LastOrDefault(l=>IsExportCredit(l.Text));
  bool generatedTail=priorCredit!=null&&prior.LastOrDefault() is Lyric tail&&tail.Text.Length==0&&Math.Abs(tail.Seconds-end)<.005;
  var finalRest=rows.FirstOrDefault(l=>l.Text.Length==0&&l.Seconds>last.Seconds&&!(generatedTail&&Math.Abs(l.Seconds-end)<.005));
  double creditAt=Math.Max(Math.Max(nominal,finalRest?.Seconds??nominal),generatedTail?priorCredit!.Seconds:nominal);
  if(end<=creditAt||creditAt<=last.Seconds)return clean+"\n";
  return ExportLyrics(rows.Where(l=>l.Text.Length>0||l.Seconds<creditAt).Concat(new[]{new Lyric(creditAt,ExportCredit),new Lyric(end,"")}),"",true)+"\n";
 }
 public static string ExportLyrics(IEnumerable<Lyric> lines,string plain,bool timed,double offset=0){
  if(!timed)return string.IsNullOrWhiteSpace(plain)?string.Join("\n",lines.Select(l=>l.Text)):plain;
  if(!double.IsFinite(offset))offset=0;
  return string.Join("\n",lines.Where(l=>double.IsFinite(l.Seconds)).Select(l=>{
   long cs=(long)Math.Round(Math.Clamp(l.Seconds-offset,0,3599999)*100,MidpointRounding.AwayFromZero);
   return $"[{cs/6000:00}:{cs/100%60:00}.{cs%100:00}]"+l.Text.Replace("\r"," ").Replace("\n"," ");
  }));
 }
 public static bool IsWithinFolder(Uri uri,string folder){
  if(!uri.IsFile)return false;
  try{var rel=Path.GetRelativePath(Path.GetFullPath(folder),Path.GetFullPath(uri.LocalPath));return !Path.IsPathRooted(rel)&&rel!=".."&&rel!="."&&!rel.StartsWith(".."+Path.DirectorySeparatorChar,StringComparison.Ordinal)&&!rel.StartsWith(".."+Path.AltDirectorySeparatorChar,StringComparison.Ordinal);}catch{return false;}
 }
 public static List<Entry> CollectionFiles(IEnumerable<Entry> rows,IEnumerable<string> ids,IEnumerable<Entry> existing){
  var excluded=existing.Select(e=>e.Location).ToHashSet(StringComparer.OrdinalIgnoreCase);
  var byId=rows.Where(e=>e.Uri.IsFile&&(e.Kind is "Music" or "Videos" or "Photos")&&!excluded.Contains(e.Location)).DistinctBy(e=>e.Location,StringComparer.OrdinalIgnoreCase).ToDictionary(e=>e.Location,StringComparer.OrdinalIgnoreCase);
  return ids.Distinct(StringComparer.OrdinalIgnoreCase).Where(byId.ContainsKey).Select(id=>byId[id]).ToList();
 }
 public static Entry? NextEntry(IEnumerable<Entry> entries,Entry current,RepeatMode mode,bool automatic,bool mixed=false){
  if(automatic&&mode==RepeatMode.One)return current;
  var list=entries.Where(e=>mixed||e.Kind==current.Kind).ToList();var index=list.FindIndex(e=>e.Location==current.Location);
  if(index<0)return list.FirstOrDefault();if(index+1<list.Count)return list[index+1];return mode==RepeatMode.All?list.FirstOrDefault():null;
 }
 public static bool NearEnd(double time,double length)=>double.IsFinite(time)&&double.IsFinite(length)&&length>0&&time>0&&time>=length-Math.Min(.65,length*.15);
 public static bool AudioEndFallback(bool observed,bool handled,bool paused,bool seeking,bool buffering,bool running,double position,double length,double stalledSeconds){
  return observed&&!handled&&!paused&&!seeking&&!buffering&&double.IsFinite(position)&&double.IsFinite(length)&&double.IsFinite(stalledSeconds)&&length>0&&position>0&&position>=length-Math.Min(.30,length*.10)&&stalledSeconds>=(running?1.2:.45);
 }
 public static List<Entry> ShuffleCandidates(IEnumerable<Entry> entries,Entry current,bool mixed=false)=>entries.Where(e=>(mixed||e.Kind==current.Kind)&&e.Location!=current.Location).DistinctBy(e=>e.Location).ToList();

 public static string Normalized(string text)=>string.Concat(text.ToLowerInvariant().Replace('đ','d').Normalize(System.Text.NormalizationForm.FormD).Where(c=>System.Globalization.CharUnicodeInfo.GetUnicodeCategory(c)!=System.Globalization.UnicodeCategory.NonSpacingMark)).Normalize(System.Text.NormalizationForm.FormC);
 // One insertion, deletion, substitution or adjacent transposition.
 static bool OneTypo(string a,string b){
  if(Math.Abs(a.Length-b.Length)>1)return false;
  if(a.Length==b.Length){
   int first=-1,second=-1;
   for(int i=0;i<a.Length;i++)if(a[i]!=b[i]){if(first<0)first=i;else if(second<0)second=i;else return false;}
   return second<0||(second==first+1&&a[first]==b[second]&&a[second]==b[first]);
  }
  if(a.Length>b.Length)(a,b)=(b,a);
  int x=0,y=0;bool skipped=false;
  while(x<a.Length&&y<b.Length){if(a[x]==b[y]){x++;y++;}else if(skipped)return false;else{skipped=true;y++;}}
  return true;
 }
 // 0 = literal/initial match, 1 = one likely typo, null = unrelated.
 public static int? MatchRank(string text,string query){
  var haystack=Normalized(text);var needle=Normalized(query).Trim();
  if(needle.Length==0||haystack.Contains(needle,StringComparison.Ordinal))return 0;
  var words=Regex.Matches(haystack,@"[\p{L}\p{N}]+").Cast<Match>().Select(m=>m.Value).ToArray();
  var parts=Regex.Matches(needle,@"[\p{L}\p{N}]+").Cast<Match>().Select(m=>m.Value).ToArray();
  if(parts.Length==0||words.Length==0)return null;
  if(parts.Length==1||parts.All(p=>p.Length==1)){
   var abbreviation=string.Concat(parts);var initials=string.Concat(words.Select(w=>w[0]));
   if(abbreviation.Length>=2&&initials.Contains(abbreviation,StringComparison.Ordinal))return 0;
   if(abbreviation.Length>=4&&abbreviation.Length<=32)
    for(int length=abbreviation.Length-1;length<=abbreviation.Length+1&&length<=initials.Length;length++)
     for(int start=0;start<=initials.Length-length;start++)
      if(OneTypo(initials.Substring(start,length),abbreviation))return 1;
  }
  if(parts.Length>words.Length||parts.Sum(p=>p.Length)<4)return null;
  for(int start=0;start<=words.Length-parts.Length;start++){
   int errors=0;bool valid=true;
   for(int i=0;i<parts.Length;i++){
    var word=words[start+i];var part=parts[i];
    if(word==part)continue;
    if(errors==0&&part.Length>=3&&word.Length>=3&&OneTypo(word,part))errors++;
    else{valid=false;break;}
   }
   if(valid)return errors;
  }
  return null;
 }
 public static bool Matches(string text,string query)=>MatchRank(text,query)!=null;
 public static bool Resumable(double seconds,double duration)=>double.IsFinite(seconds)&&double.IsFinite(duration)&&seconds>=5&&duration>15&&seconds<duration-8;

 public static bool Network(Uri u)=>new[]{"http","https","rtsp","rtmp","rtmps"}.Contains(u.Scheme)&&!string.IsNullOrEmpty(u.Host)&&string.IsNullOrEmpty(u.UserInfo);
 public static bool Hls(string text)=>text.Split('\n').Any(x=>x.Trim().StartsWith("#EXT-X-",StringComparison.OrdinalIgnoreCase));
 public static List<Entry> Parse(string text,Uri origin) {
  if(Hls(text))return new();
  var first=text.Trim().TrimStart('\uFEFF');
  if(first.StartsWith('<')||first.StartsWith('{')||first.StartsWith('['))return new();
  bool hasHeader=first.StartsWith("#EXTM3U",StringComparison.OrdinalIgnoreCase);
  var result=new List<Entry>();var seen=new HashSet<string>();string title="",group="";string? logo=null;
  foreach(var line in text.Split('\n')){
   var s=line.Trim().TrimStart('\uFEFF');if(s.StartsWith("#EXTINF:",StringComparison.OrdinalIgnoreCase)){
    bool quoted=false;int comma=-1;for(int i=0;i<s.Length;i++){if(s[i]=='"')quoted=!quoted;if(s[i]==','&&!quoted){comma=i;break;}}
    title=comma<0?"":s[(comma+1)..].Trim();group=Regex.Match(s,"group-title=\"([^\"]*)\"").Groups[1].Value;var lg=Regex.Match(s,"tvg-logo=\"([^\"]*)\"").Groups[1].Value;logo=string.IsNullOrWhiteSpace(lg)?null:lg;continue;
   }
   if(s.StartsWith("#EXTGRP:",StringComparison.OrdinalIgnoreCase)){group=s[8..];continue;}
   if(s.Length==0||s.StartsWith('#'))continue;
   if(!hasHeader&&!origin.IsFile&&(!Uri.TryCreate(s,UriKind.Absolute,out var absolute)||!Network(absolute))){title=group="";logo=null;continue;}
   if(Uri.TryCreate(origin,s,out var u)&&(Network(u)||(origin.IsFile&&u.IsFile))&&Entry.KindOf(u)!="Playlists"&&seen.Add(u.AbsoluteUri))result.Add(Entry.From(u,title,group,logo));
   title=group="";logo=null;if(result.Count>=30000)break;
  }return result;
 }
 public static List<Entry> Scan(IEnumerable<string> folders,IEnumerable<string>? excluding=null){
  var result=new List<Entry>();var seen=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
  var opts=new EnumerationOptions{RecurseSubdirectories=false,IgnoreInaccessible=true,AttributesToSkip=FileAttributes.Hidden|FileAttributes.System|FileAttributes.ReparsePoint};
  var hidden=(excluding??Array.Empty<string>()).Select(Path.GetFullPath).ToArray();
  bool Hidden(string path)=>hidden.Any(root=>path.Equals(root,StringComparison.OrdinalIgnoreCase)||path.StartsWith(Path.TrimEndingDirectorySeparator(root)+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase));
  var todo=new Stack<string>(folders);var visited=new HashSet<string>(StringComparer.OrdinalIgnoreCase);
  while(todo.Count>0){try{var root=Path.GetFullPath(todo.Pop());if(Hidden(root)||!visited.Add(root))continue;foreach(var child in Directory.EnumerateDirectories(root,"*",opts))if(!Hidden(child))todo.Push(child);foreach(var f in Directory.EnumerateFiles(root,"*",opts)){if(result.Count>=30000)return result;var e=Entry.Local(new Uri(Path.GetFullPath(f)));if(e.Kind!="Other"&&seen.Add(e.Location))result.Add(e);}}catch(IOException){}catch(UnauthorizedAccessException){}}
  return result.OrderBy(x=>x.Name,StringComparer.CurrentCultureIgnoreCase).ToList();
 }
 public static string[] Sidecars(Uri u,params string[] extensions){
  if(!u.IsFile)return [];try{var stem=Path.GetFileNameWithoutExtension(u.LocalPath);return Directory.EnumerateFiles(Path.GetDirectoryName(u.LocalPath)!).Where(f=>extensions.Contains(Path.GetExtension(f),StringComparer.OrdinalIgnoreCase)&&(Path.GetFileNameWithoutExtension(f).Equals(stem,StringComparison.OrdinalIgnoreCase)||Path.GetFileNameWithoutExtension(f).StartsWith(stem+".",StringComparison.OrdinalIgnoreCase)||Path.GetFileNameWithoutExtension(f).StartsWith(stem+"-",StringComparison.OrdinalIgnoreCase))).Order().ToArray();}catch{return [];}
 }
 public static List<Lyric> Lrc(string text){
  var result=new List<Lyric>();double offset=0;var om=LrcOffsetRegex.Match(text);if(om.Success&&double.TryParse(om.Groups[1].Value,out var ms))offset=ms/1000;
  foreach(var line in text.Split('\n')){var matches=LrcTagRegex.Matches(line);if(matches.Count==0)continue;var last=matches[^1];var value=line[(last.Index+last.Length)..].Trim();foreach(Match m in matches){if(double.TryParse(m.Groups[2].Value,System.Globalization.CultureInfo.InvariantCulture,out var sec)&&sec<60)result.Add(new(Math.Max(0,int.Parse(m.Groups[1].Value)*60+sec+offset),value));}}
  return result.OrderBy(x=>x.Seconds).ToList();
 }
 public static (string Title,string? Year) TitleYear(Uri u){var s=Regex.Replace(Path.GetFileNameWithoutExtension(u.LocalPath).Replace('.',' ').Replace('_',' '),@"(?i)\b(480p|720p|1080p|2160p|4k|bluray|brrip|web[- ]?dl|webrip|x264|x265|hevc|h264|h265)\b.*$","").Trim();var m=Regex.Match(s,@"\b(19|20)\d{2}\b");return m.Success&&m.Index>0?(s[..m.Index].Trim(' ','(',')','[',']','-'),m.Value):(s,null);}
}
static class LyricsLookup {
 public static string Repair(string value){
  var result=value;
  for(int n=0;n<2;n++){
   if(!new[]{"Ã","Ä","Â","á»","áº","â€","Æ"}.Any(result.Contains))break;
   try{var bytes=new List<byte>();const string cp="€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ";foreach(char ch in result){int i=cp.IndexOf(ch);if(i>=0)bytes.Add((byte)(128+i));else if(ch<=255)bytes.Add((byte)ch);else throw new FormatException();}var decoded=new System.Text.UTF8Encoding(false,true).GetString(bytes.ToArray());if(decoded==result)break;result=decoded;}catch{break;}
  }
  return result;
 }
 public static string Key(string s)=>Regex.Replace(Library.Normalized(Repair(s)),@"[^\p{L}\p{N}]+"," ").Trim();
 public static string Artist(string s)=>Regex.Replace(Key(s),@"\s+idol$","");
 public static string Clean(string s){
  s=Regex.Replace(Repair(s),@"(?i)\.(mp3|flac|wav|m4a|aac|ogg|opus|wma|alac|ape)$","").Replace('_',' ').Replace('.',' ');
  s=Regex.Replace(s,@"^\s*\d{1,3}\s*[-._ ]+\s*","");
  s=Regex.Replace(s,@"(?i)[\(\[][^)\]]*(official|lyrics?|audio|video|mv|hq|hd|kbps|320k|128k)[^)\]]*[\)\]]"," ");
  s=Regex.Replace(s,@"(?i)\s*(?:[-|]\s*)?\b(official\s*(music\s*video|audio|video|mv)?|lyrics?|lyric\s*video|320\s*kbps|128\s*kbps|high\s*quality|full\s*hd)\b\s*$","");
  return Regex.Replace(s,@"\s+"," ").Trim(' ','-','_','|');
 }
 public static double Similarity(string a,string b){
  a=new string(a.Take(160).ToArray());b=new string(b.Take(160).ToArray());
  if(a==b)return a.Length==0?0:1;if(a.Length==0||b.Length==0)return 0;
  var prev=Enumerable.Range(0,b.Length+1).ToArray();
  for(int i=0;i<a.Length;i++){var next=new int[b.Length+1];next[0]=i+1;for(int j=0;j<b.Length;j++)next[j+1]=Math.Min(Math.Min(next[j]+1,prev[j+1]+1),prev[j]+(a[i]==b[j]?0:1));prev=next;}
  return 1-(double)prev[b.Length]/Math.Max(a.Length,b.Length);
 }
 public static double ArtistSimilarity(string left,string right){
  var a=Artist(left);var b=Artist(right);if(a.Length==0||b.Length==0)return 0;
  var aa=string.Join(" ",a.Split(' ',StringSplitOptions.RemoveEmptyEntries).OrderBy(x=>x,StringComparer.Ordinal));
  var bb=string.Join(" ",b.Split(' ',StringSplitOptions.RemoveEmptyEntries).OrderBy(x=>x,StringComparer.Ordinal));
  return aa==bb?1:Math.Max(Similarity(a,b),Similarity(aa,bb));
 }
 public static double TitleSimilarity(IEnumerable<string> titles,string title)=>titles.Select(t=>Similarity(Key(Clean(t)),Key(Clean(title)))).DefaultIfEmpty(0).Max();
 public static bool DurationCompatible(double local,double remote,double title,double artist)=>double.IsFinite(local)&&double.IsFinite(remote)&&local>0&&remote>0&&(Math.Abs(local-remote)<=15||(title>=.90&&artist>=.75&&Math.Abs(local-remote)<=25));
 public static double? ArtworkScore(IEnumerable<string> titles,string artist,string title,string performer){var ts=TitleSimilarity(titles,title);var ars=ArtistSimilarity(artist,performer);return (ts>=.82&&ars>=.65)||(ts>=.93&&ars>=.55)?ts*70+ars*30:null;}
 public static string[] Aliases(string artist)=>new[]{artist,string.Join(" ",artist.Split(' ',StringSplitOptions.RemoveEmptyEntries).Reverse()),Artist(artist)}.Where(x=>x.Length>0).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
 public static string[] Titles(string title,string file,string artist){
  var result=new List<string>();void Add(string v){var c=Clean(v);if(c.Length>0&&!result.Contains(c))result.Add(c);}
  foreach(var v in new[]{title,file}){Add(v);foreach(var p in v.Split(" - "))if(Artist(p)!=Artist(artist))Add(p);var k=Key(Clean(v));var a=Artist(artist);if(a.Length>0&&k.EndsWith(" "+a,StringComparison.Ordinal))Add(k[..^(a.Length+1)]);if(a.Length>0&&k.StartsWith(a+" ",StringComparison.Ordinal))Add(k[(a.Length+1)..]);}
  return result.Take(6).ToArray();
 }
 public static double Duration(JsonElement r)=>r.TryGetProperty("duration",out var d)&&d.TryGetDouble(out var n)?n:0;
 public static string[]? Canonical(string title,string file,string artist,double duration,JsonElement row){
  var name=row.Text("trackName").Trim();var performer=row.Text("artistName").Trim();
  if(name.Length==0||performer.Length==0||!Titles(title,file,artist).Any(t=>Key(t)==Key(name)))return null;
  var actual=Duration(row);bool known=double.IsFinite(duration)&&duration>0&&actual>0;
  if(artist.Length==0?(!known||Math.Abs(duration-actual)>4):ArtistSimilarity(artist,performer)<.92)return null;
  if(known&&Math.Abs(duration-actual)>25)return null;
  return new[]{name,performer};
 }
 public static double? Score(string[] titles,string artist,double duration,JsonElement row){
  var name=Key(Clean(row.Text("trackName")));var a=Artist(artist);var ars=ArtistSimilarity(a,row.Text("artistName"));
  double ts=titles.Select(t=>{var k=Key(t);var raw=Similarity(k,name);return name.Length>=7&&(" "+k+" ").Contains(" "+name+" ",StringComparison.Ordinal)?Math.Max(raw,.91):raw;}).DefaultIfEmpty(0).Max();
  var actual=Duration(row);bool known=double.IsFinite(duration)&&duration>0&&actual>0;var diff=known?Math.Abs(actual-duration):0;
  bool synced=row.Text("syncedLyrics").Length>0,plain=row.Text("plainLyrics").Length>0;
  if((row.TryGetProperty("instrumental",out var instrumental)&&instrumental.ValueKind==JsonValueKind.True)||(!synced&&!plain))return null;
  if(a.Length==0){if(ts<.99||!known||diff>4)return null;}
  else{if(!((ts>=.82&&ars>=.65)||(ts>=.93&&ars>=.55)))return null;if(known?!DurationCompatible(duration,actual,ts,ars):ts<.93||ars<.75)return null;}
  return ts*60+ars*30+(known?Math.Max(0,15-diff*.5):0)+(synced?5:0);
 }
 public static string[] ManualQueries(string title,string artist,string? searchQuery=null){
  title=Clean(title);artist=Repair(artist).Trim();var terms=(searchQuery??title).Split(new[]{';','|','\n'},StringSplitOptions.RemoveEmptyEntries).Select(t=>t.Trim()).Where(t=>t.Length>0).Distinct(StringComparer.OrdinalIgnoreCase).Take(8).ToArray();
  var urls=new List<string>();void Add(params (string,string)[] pairs){if(pairs.Any(p=>string.IsNullOrWhiteSpace(p.Item2)))return;var u=Providers.Query("https://lrclib.net/api/search",pairs);if(!urls.Contains(u,StringComparer.OrdinalIgnoreCase))urls.Add(u);}
  foreach(var term in terms)Add(("q",term));
  foreach(var a in Aliases(artist)){
   Add(("q",title+" "+a));Add(("track_name",title),("artist_name",a));Add(("track_name",Key(title)),("artist_name",a));Add(("q",Key(title)+" "+Key(a)));
  }
  foreach(var term in terms)Add(("q",Key(term)));
  Add(("track_name",title));Add(("q",title));Add(("q",Key(title)));
  foreach(var term in terms){var target=Key(term)==Key(title+" "+artist)||Key(term)==Key(artist+" "+title)?title:term;Add(("track_name",target));Add(("track_name",target),("artist_name",artist));var words=Key(target).Split(' ',StringSplitOptions.RemoveEmptyEntries);if(words.Length>=4){Add(("q",string.Join(" ",words.Take(3))));Add(("q",string.Join(" ",words.TakeLast(4))));}}
  return urls.Take(32).ToArray();
 }
 public static List<ManualLyric> MergeManual(IEnumerable<ManualLyric> rows,string title,string artist,double duration,string? searchQuery=null){
  var t=Key(title);var a=Artist(artist);var terms=(searchQuery??title).Split(new[]{';','|','\n'},StringSplitOptions.RemoveEmptyEntries).Select(Key).ToArray();
  double Rank(ManualLyric row){
   string rt=Key(row.Title),ra=Artist(row.Artist);double diff=duration>0&&row.Duration>0?Math.Abs(duration-row.Duration):999;
   double target=Math.Max(Similarity(t,rt),terms.Select(q=>Math.Max(Similarity(q,rt),Similarity(q,Key(row.Title+" "+row.Artist)))).DefaultIfEmpty(0).Max());
   return target*100+ArtistSimilarity(a,ra)*60+(t.Length>0&&t==rt?45:0)+(a.Length>0&&a==ra?65:0)+(diff<=4?35:Math.Max(0,15-diff))+(row.HasTiming?12:0);
  }
  return rows.GroupBy(x=>x.Id).Select(g=>g.OrderByDescending(x=>x.HasTiming).LastOrDefault(x=>x.HasTiming)??g.Last()).OrderByDescending(Rank).ThenBy(x=>x.Id,StringComparer.Ordinal).ToList();
 }
 public static async Task<List<ManualLyric>> SearchManual(string title,string artist,double duration,CancellationToken token,string? searchQuery=null){
  var urls=ManualQueries(title,artist,searchQuery).ToList();
  if(double.IsFinite(duration)&&duration>=1&&duration<=3600&&artist.Length>0)foreach(var name in new[]{Clean(title),Key(title)}.Distinct(StringComparer.OrdinalIgnoreCase))urls.Insert(0,Providers.Query("https://lrclib.net/api/get-cached",("track_name",name),("artist_name",artist),("album_name",""),("duration",Math.Round(duration).ToString(System.Globalization.CultureInfo.InvariantCulture))));
  async Task<List<ManualLyric>?> Fetch(string url){
   try{
    using var timeout=CancellationTokenSource.CreateLinkedTokenSource(token);timeout.CancelAfter(TimeSpan.FromSeconds(8));
    using var data=await Providers.Json(url,timeout.Token,new Dictionary<string,string>{{"Cache-Control","no-cache"}});
    var candidates=data.RootElement.ValueKind==JsonValueKind.Array?data.RootElement.EnumerateArray().ToArray():new[]{data.RootElement};var found=new List<ManualLyric>();
    foreach(var row in candidates){
     if(row.ValueKind!=JsonValueKind.Object||(row.TryGetProperty("instrumental",out var instrumental)&&instrumental.ValueKind==JsonValueKind.True))continue;
     var name=row.Text("trackName");var performer=row.Text("artistName");var album=row.Text("albumName");var synced=row.Text("syncedLyrics");var plain=row.Text("plainLyrics");var length=Duration(row);
     if(name.Length==0||(synced.Length==0&&plain.Length==0)||synced.Length+plain.Length>256*1024)continue;
     var id=row.TryGetProperty("id",out var key)?key.ToString():name+"|"+performer+"|"+album+"|"+length;
     found.Add(new(id,name,performer,album,double.IsFinite(length)&&length>0?length:0,synced,plain));
    }
    return found;
   }catch when(!token.IsCancellationRequested){return null;}
  }
  var all=new List<ManualLyric>();bool success=false;
  foreach(var batch in urls.Distinct().Chunk(4)){token.ThrowIfCancellationRequested();foreach(var rows in await Task.WhenAll(batch.Select(Fetch)))if(rows!=null){success=true;all.AddRange(rows);}}
  token.ThrowIfCancellationRequested();if(!success)throw new IOException("Lyric search failed");
  return MergeManual(all,title,artist,duration,searchQuery);
 }
 public static async Task<JsonElement?> Find(string title,string file,string artist,string album,double duration,CancellationToken token){
  var titles=Titles(title,file,artist);if(titles.Length==0)return null;
  if(artist.Length>0){var p=new List<(string,string)>{("track_name",titles[0]),("artist_name",artist)};if(album.Length>0)p.Add(("album_name",album));if(double.IsFinite(duration)&&duration>=1&&duration<=3600)p.Add(("duration",Math.Round(duration).ToString(System.Globalization.CultureInfo.InvariantCulture)));try{using var data=await Providers.Json(Providers.Query("https://lrclib.net/api/get",p.ToArray()),token);if(Score(titles,artist,duration,data.RootElement)!=null&&data.RootElement.Text("syncedLyrics").Length>0)return data.RootElement.Clone();}catch when(!token.IsCancellationRequested){}}
  var queries=ManualQueries(titles[0],artist).ToList();void Add(params (string,string)[] p){var q=Providers.Query("https://lrclib.net/api/search",p);if(!queries.Contains(q))queries.Add(q);}
  var words=Key(titles[0]).Split(' ',StringSplitOptions.RemoveEmptyEntries);
  if(artist.Length>0&&words.Length>0&&!token.IsCancellationRequested){
   var q="recording:("+string.Join(" AND ",words.Select(w=>w+"~1"))+") AND artist:("+Artist(artist)+")";
   try{using var data=await Providers.Json(Providers.Query("https://musicbrainz.org/ws/2/recording",("query",q),("fmt","json"),("limit","5")),token);foreach(var r in data.RootElement.GetProperty("recordings").EnumerateArray().Take(3)){var t=r.Text("title");if(Similarity(Key(t),Key(titles[0]))<.82)continue;var a=r.TryGetProperty("artist-credit",out var c)?string.Join(" ",c.EnumerateArray().Select(x=>x.Text("name"))):"";if(ArtistSimilarity(a,artist)>=.65)Add(("track_name",t),("artist_name",a));}}catch when(!token.IsCancellationRequested){}
  }
  foreach(var t in titles.Take(3)){if(artist.Length>0){Add(("track_name",t),("artist_name",artist));Add(("track_name",Key(t)),("artist_name",Artist(artist)));}Add(("q",t));}
  if(artist.Length>0)Add(("q",Artist(artist)));
  JsonElement? best=null;double bestScore=double.NegativeInfinity;
  foreach(var q in queries.Take(24)){token.ThrowIfCancellationRequested();try{using var data=await Providers.Json(q,token);foreach(var row in data.RootElement.EnumerateArray()){var score=Score(titles,artist,duration,row);if(score is double v&&v>bestScore){bestScore=v;best=row.Clone();}}if(bestScore>=98&&best is JsonElement candidate&&candidate.Text("syncedLyrics").Length>0&&Key(candidate.Text("trackName"))==Key(titles[0])&&ArtistSimilarity(candidate.Text("artistName"),artist)>=.92)return best;}catch when(!token.IsCancellationRequested){}}
  return best;
 }
}
record ManualLyric(string Id,string Title,string Artist,string Album,double Duration,string Synced,string Plain){
 public bool HasTiming=>Library.Lrc(Synced).Count>0;
 public string DisplayText=>string.IsNullOrEmpty(Plain)?string.Join("\n",Library.Lrc(Synced).Select(x=>x.Text)):Plain;
}
record SelectedLyric(ManualLyric Result,bool Timed);
record StreamSource(string Location,List<Entry> Entries,bool RemoteManifest=false){
 public string Name{get{var uri=new Uri(Location);return uri.IsFile?Path.GetFileName(uri.LocalPath):uri.Host+" / "+Path.GetFileName(uri.AbsolutePath);}}
}
record MtpFolderSource(string DeviceId,string DeviceName,string ObjectId,string DisplayPath){
 public string Key=>DeviceId+"|"+ObjectId;
 public string Label=>string.IsNullOrWhiteSpace(DisplayPath)?DeviceName:$"{DeviceName} · {DisplayPath}";
}
sealed class Preferences {
 public List<MtpFolderSource> MtpFolders{get;set;}=new();
 public HashSet<string> DisabledMtpFolders{get;set;}=new();
 public Dictionary<string,string> ShortcutOverrides{get;set;}=new();
 public bool SlideshowPairPortraits{get;set;}=true;
 public double SlideshowTransitionSeconds{get;set;}=.35;
 public double SlideshowCornerRadius{get;set;}=14;
 public string SlideshowBackground{get;set;}="#101014";
 public bool HideWindowAtLogin{get;set;}
 public string CoverPromptMode{get;set;}="algorithm";
 public bool TvReceiverEnabled{get;set;}
 public string TvReceiverPin{get;set;}="";
 public string TvReceiverToken{get;set;}="";
 public double TvLyricOffset{get;set;}
 public double? WindowLeft{get;set;}
 public double? WindowTop{get;set;}
 public double? WindowWidth{get;set;}
 public double? WindowHeight{get;set;}
 public bool WindowMaximized{get;set;}
 public bool DefaultGroupVideo{get;set;}=true;
 public bool DefaultGroupAudio{get;set;}=true;
 public bool DefaultGroupImages{get;set;}=true;
 public bool DefaultGroupPlaylists{get;set;}=true;
 public bool ShowRecommendations{get;set;}=true;
 public List<StreamSource> StreamSources{get;set;}=new();
 public List<SavedCollection> Collections{get;set;}=new();
 public HashSet<string> DisabledStreamSources{get;set;}=new();
 public Dictionary<string,HashSet<string>> DisabledStreamGroups{get;set;}=new();
 public Dictionary<string,HashSet<string>> DisabledStreamChannels{get;set;}=new();
 public bool AlwaysOnTop{get;set;}
 public bool DisableEffects{get;set;}
 public bool DebugEnabled{get;set;}
 public bool SpectrumEnabled{get;set;}=true;
 public int SpectrumStyle{get;set;}=1;
 public bool KeepDisplayAwake{get;set;}=true;
 public bool KeepDisplayAwakeForMusic{get;set;}
 public Dictionary<string,MediaHabit> LocalHabits{get;set;}=new();
 public string LibrarySort{get;set;}="Name";
 public bool LibrarySortDescending{get;set;}
 public bool Shuffle{get;set;}
 public double Volume{get;set;}=80;
 public string LastSection{get;set;}="Home";
 public string LastMediaFilter{get;set;}="All media";
 public string LastFolderFilter{get;set;}="";
 public string LastLibraryAnchor{get;set;}="";
 public bool LastExpandedPlayer{get;set;}
 public bool GridMedia{get;set;}=true;
 public bool LyricsShown{get;set;}=true;
 public bool LyricsExpanded{get;set;}
 public Entry? StartupVideo{get;set;}
 public string SubtitleFont{get;set;}="Segoe UI";
 public int SubtitleSize{get;set;}=36;
 public string SubtitleColor{get;set;}="#FFFFFF";
 public bool SubtitleBackground{get;set;}
 public bool AutoPiP{get;set;}
 public double LibraryCardDensity{get;set;}=158;
 public bool CombinedQuickControls{get;set;}
 public bool SlideshowFullscreen{get;set;}=true;
 public bool AutoFindSubtitles{get;set;}=true;
 public bool MediaGestures{get;set;}=true;
 public bool HorizontalSwipe{get;set;}=true;
 public bool InvertSwipeDirection{get;set;}
 public string SlideshowEffect{get;set;}="slide";
 public bool SlideshowShuffle{get;set;}
 public List<Entry> SlideshowMusic{get;set;}=new();
 public bool SlideshowAutoStart{get;set;}
 public bool SlideshowLoop{get;set;}=true;
 public double SlideshowSeconds{get;set;}=5;
 public double WindowTransportButtonScale{get;set;}=1;
 public double FullscreenTransportButtonScale{get;set;}=1;
 public double WindowTransportHeightScale{get;set;}=1;
 public double FullscreenTransportHeightScale{get;set;}=1;
 public double LyricFontSize{get;set;}=16;
 public double LyricLineSpacing{get;set;}=9;
 public double? FullscreenLyricFontSize{get;set;}
 public double? FullscreenLyricLineSpacing{get;set;}
 public bool LyricBold{get;set;}
 public bool LyricCentered{get;set;}
 public string LyricFontFamily{get;set;}="system";
 public Dictionary<string,SelectedLyric> SelectedLyrics{get;set;}=new();
 public Dictionary<string,SelectedLyric> AutomaticLyrics{get;set;}=new();
 public RepeatMode RepeatMode{get;set;}=RepeatMode.Off; public string UiLanguage{get;set;}="en"; public string Theme{get;set;}="Graphite Purple"; public bool AutoRefresh{get;set;}=true; public bool ReopenLastFile{get;set;}=true; public bool RestoreLastPosition{get;set;}=true; public bool ResumeUnfinishedVideos{get;set;}=false; public bool EmbedMusicMetadata{get;set;}=false; public bool AutoplayRestoredFile{get;set;}=false; public Entry? LastSession{get;set;} public double LastSessionPosition{get;set;} public Dictionary<string,double> Resume{get;set;}=new(); public Dictionary<string,double> LyricOffsets{get;set;}=new(); public Dictionary<string,double> SubtitleOffsets{get;set;}=new(); public List<Entry> History{get;set;}=new(); public bool DefaultPromptShown{get;set;} public List<string>? Folders{get;set;} public List<string> HiddenFolders{get;set;}=new(); public HashSet<string> Favorites{get;set;}=new();public bool LyricSeek{get;set;}=true; public bool QuickControls{get;set;} public Dictionary<string,string[]> MetadataOverrides{get;set;}=new(); public Dictionary<string,string[]> ResolvedSongs{get;set;}=new(); public bool Online{get;set;} public string Language{get;set;}="vi";
 static string FileName=>Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"OpenMediaPlayer","settings.json");
 public static Preferences Load(){try{return JsonSerializer.Deserialize<Preferences>(File.ReadAllText(FileName))??new();}catch{return new();}}
 public void Save(){string temporary=FileName+"."+Guid.NewGuid().ToString("N")+".tmp";try{Directory.CreateDirectory(Path.GetDirectoryName(FileName)!);File.WriteAllText(temporary,JsonSerializer.Serialize(this));File.Move(temporary,FileName,true);}catch{}finally{try{if(File.Exists(temporary))File.Delete(temporary);}catch{}}}
}
static class Providers {
 static readonly HttpClient Http=new(){Timeout=TimeSpan.FromSeconds(20)};
 static Providers(){Http.DefaultRequestHeaders.UserAgent.ParseAdd("OpenMediaPlayer/0.4");}
 public static string Query(string path,params (string,string)[] p)=>path+"?"+string.Join("&",p.Select(x=>Uri.EscapeDataString(x.Item1)+"="+Uri.EscapeDataString(x.Item2)));
 public static async Task<byte[]> Bytes(string url,CancellationToken token,Dictionary<string,string>? headers=null,string? body=null,int cap=8*1024*1024){
  if(!Uri.TryCreate(url,UriKind.Absolute,out var u)||u.Scheme!="https")throw new InvalidDataException("HTTPS required");
  using var req=new HttpRequestMessage(body==null?HttpMethod.Get:HttpMethod.Post,u);if(headers!=null)foreach(var h in headers)req.Headers.TryAddWithoutValidation(h.Key,h.Value);
  if(body!=null)req.Content=new StringContent(body,System.Text.Encoding.UTF8,"application/json");
  using var resp=await Http.SendAsync(req,HttpCompletionOption.ResponseHeadersRead,token);resp.EnsureSuccessStatusCode();if(resp.RequestMessage?.RequestUri?.Scheme!="https")throw new InvalidDataException("HTTPS required");
  using var stream=await resp.Content.ReadAsStreamAsync(token);using var output=new MemoryStream();var buffer=new byte[16384];int n;while((n=await stream.ReadAsync(buffer,token))>0){if(output.Length+n>cap)throw new InvalidDataException("Response too large");output.Write(buffer,0,n);}return output.ToArray();
 }
 public static async Task<JsonDocument> Json(string url,CancellationToken token,Dictionary<string,string>? headers=null,string? body=null)=>JsonDocument.Parse(await Bytes(url,token,headers,body));
 public static string Text(this JsonElement e,string key)=>e.TryGetProperty(key,out var v)&&v.ValueKind==JsonValueKind.String?v.GetString()??"":"";
 public static int Number(this JsonElement e,string key)=>e.TryGetProperty(key,out var v)&&v.TryGetInt32(out var n)?n:0;
}
