using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace OpenMediaPlayer;
sealed partial class MainWindow { string subdlKey=""; }
internal static class SubdlSearch
{
    static string Code(string language)=>language.ToLowerInvariant() switch{"zh-cn" or "zh" => "ZH",_=>language.ToUpperInvariant()};
    static bool Safe(string path)=>path.StartsWith("/subtitle/",StringComparison.Ordinal)&&!path.Contains("..")&&!path.Contains('%')&&!path.Contains('\\')&&!path.Contains('?')&&!path.Contains('#')&&Regex.IsMatch(path,@"^/subtitle/[A-Za-z0-9/_\-.]+$");
    public static void Test(){if(Safe("/subtitle/../x")||Safe("/subtitle/%2e/x")||!Safe("/subtitle/folder/x.srt")||Code("zh-cn")!="ZH")throw new Exception("SubDL URL/language policy");}
    public static async Task<List<Subtitle>> Search(Entry item,string title,string? year,string language,string key,CancellationToken token)
    {
        if(string.IsNullOrWhiteSpace(title))return new();
        var code=Code(language);
        var args=new List<(string,string)>{("api_key",key),("film_name",title),("languages",code),("subs_per_page","20"),("unpack","1"),("client","custom_integration")};
        if(year!=null)args.Add(("year",year));
        var match=Regex.Match(item.Name,@"(?i)S(\d{1,2})E(\d{1,3})");
        int? season=null,episode=null;
        if(match.Success&&int.TryParse(match.Groups[1].Value,out int sn)&&int.TryParse(match.Groups[2].Value,out int ep)){
            season=sn;episode=ep;args.Add(("type","tv"));args.Add(("season_number",sn.ToString()));args.Add(("episode_number",ep.ToString()));
        }else args.Add(("type","movie"));
        using var doc=await Providers.Json(Providers.Query("https://api.subdl.com/api/v1/subtitles",args.ToArray()),token);
        var root=doc.RootElement;var list=new List<Subtitle>();
        if(!root.TryGetProperty("results",out var results)||results.ValueKind!=JsonValueKind.Array||results.GetArrayLength()==0||
           !root.TryGetProperty("subtitles",out var subtitles)||subtitles.ValueKind!=JsonValueKind.Array)return list;
        var first=results[0];if(GuestSubtitles.Normal(first.Text("name"))!=GuestSubtitles.Normal(title)||(year!=null&&first.Number("year").ToString()!=year))return list;
        var seen=new HashSet<string>();
        foreach(var row in subtitles.EnumerateArray().Take(100)){
            if(!row.TryGetProperty("unpack_files",out var files)||files.ValueKind!=JsonValueKind.Array)continue;
            foreach(var file in files.EnumerateArray().Take(100)){
                var name=file.Text("name");var path=file.Text("url");
                if(!name.EndsWith(".srt",StringComparison.OrdinalIgnoreCase)||!Safe(path)||!file.Text("language").Equals(code,StringComparison.OrdinalIgnoreCase))continue;
                if(season.HasValue&&(file.Number("season")!=season.Value||file.Number("episode")!=episode!.Value))continue;
                if(seen.Add(path))list.Add(new Subtitle(-1-list.Count,"[SubDL] "+name,language,file.Text("release_name"),0,null,"https://dl.subdl.com"+path));
            }
        }
        return list;
    }
    public static async Task<byte[]> Download(string url,CancellationToken token)
    {
        if(!Uri.TryCreate(url,UriKind.Absolute,out var uri)||uri.Scheme!="https"||uri.Host!="dl.subdl.com"||!uri.IsDefaultPort||uri.UserInfo.Length!=0||!Safe(uri.PathAndQuery))throw new InvalidDataException("Unexpected SubDL URL");
        var data=await Providers.Bytes(url,token);GuestSubtitles.ValidateSrt(data);return data;
    }
}
