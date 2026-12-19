using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace OpenMediaPlayer;
internal static class GuestSubtitles
{
    const string Host="https://subtitles.website";
    internal static string Normal(string s)=>Regex.Replace(s.Normalize(NormalizationForm.FormD).ToLowerInvariant(),@"[^\p{L}\p{N}]","");
    static bool Id(string s)=>Regex.IsMatch(s,@"^[A-Za-z0-9_-]{1,100}$");
    public static List<Subtitle> Parse(JsonElement root,string title,string? year,string language,string filename)
    {
        var list=new List<Subtitle>();var seen=new HashSet<string>();var episode=Regex.Match(filename,@"(?i)S\d{1,2}E\d{1,3}");
        if(!root.TryGetProperty("data",out var data)||data.ValueKind!=JsonValueKind.Array)return list;
        foreach(var row in data.EnumerateArray().Take(100)){
            string doc=row.Text("id"),film=row.Text("film_title"),release=row.Text("release");
            if(!Id(doc)||Normal(film)!=Normal(title)||!row.Text("format").Equals("srt",StringComparison.OrdinalIgnoreCase))continue;
            if(!row.TryGetProperty("language",out var lang)||lang.ValueKind!=JsonValueKind.Object||!lang.Text("code").Equals(language,StringComparison.OrdinalIgnoreCase))continue;
            if(release.Length==0)release=film;
            if(episode.Success&&!release.Contains(episode.Value,StringComparison.OrdinalIgnoreCase))continue;
            var releaseYear=Regex.Match(release,@"\b(?:19|20)\d{2}\b");
            if(year!=null&&releaseYear.Success&&releaseYear.Value!=year)continue;
            if(seen.Add(doc))list.Add(new Subtitle(-100000-list.Count,"[Subtitle Search] "+release,language,release,row.Number("downloads"),doc));
        }
        return list;
    }
    public static async Task<List<Subtitle>> Search(Entry entry,string title,string? year,string language,CancellationToken token)
    {
        using var doc=await Providers.Json(Providers.Query(Host+"/strapi/api/search/subtitles",("title",title),("language",language),("format","srt")),token);
        return Parse(doc.RootElement,title,year,language,entry.Name);
    }
    public static bool SafePath(string path)=>path.StartsWith("/uploads/",StringComparison.Ordinal)&&
        !path.Contains("..")&&!path.Contains('%')&&!path.Contains('\\')&&!path.Contains('?')&&!path.Contains('#')&&
        Regex.IsMatch(path,@"^/uploads/[A-Za-z0-9/_\-.]+$")&&path.EndsWith(".srt",StringComparison.OrdinalIgnoreCase);
    internal static string DownloadUrl(string path)=>SafePath(path)?Host+"/strapi"+path:throw new InvalidDataException("Unexpected subtitle path");
    public static async Task<byte[]> Download(string id,CancellationToken token)
    {
        if(!Id(id))throw new InvalidDataException("Invalid guest subtitle ID");
        using var doc=await Providers.Json(Host+"/strapi/api/search/download/"+id,token);
        var path=doc.RootElement.Text("download_url");if(!SafePath(path))throw new InvalidDataException("Unexpected subtitle path");
        var bytes=await Providers.Bytes(DownloadUrl(path),token);
        ValidateSrt(bytes);return bytes;
    }
    internal static void ValidateSrt(byte[] bytes)
    {
        var text=bytes.Length>=2&&(bytes[0]==255&&bytes[1]==254)?Encoding.Unicode.GetString(bytes):bytes.Length>=2&&(bytes[0]==254&&bytes[1]==255)?Encoding.BigEndianUnicode.GetString(bytes):Encoding.UTF8.GetString(bytes);
        if(!Regex.IsMatch(text,@"\d{2}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{2}:\d{2}:\d{2}"))throw new InvalidDataException("Invalid SRT subtitle");
    }
    public static void Test()
    {
        using var doc=JsonDocument.Parse("""{"data":[{"id":"ok","film_title":"Film","format":"srt","language":{"code":"vi"},"release":"Film.S01E02.2024"},{"id":"bad","film_title":"Film","format":"srt","language":{"code":"en"},"release":"Film.S01E02.2024"},{"id":"wrong","film_title":"Film","format":"srt","language":{"code":"vi"},"release":"Film.S01E03.2024"}]}""");
        if(Parse(doc.RootElement,"Film","2024","vi","Film.S01E02").Count!=1||SafePath("/uploads/../bad.srt")||SafePath("/uploads/%2e%2e/bad.srt")||!SafePath("/uploads/good.srt")||DownloadUrl("/uploads/good.srt")!="https://subtitles.website/strapi/uploads/good.srt")throw new Exception("Guest subtitle policy");
    }
}
