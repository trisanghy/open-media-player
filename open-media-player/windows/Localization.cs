using System.IO;
using System.Text.Json;
namespace OpenMediaPlayer;
static class I18n {
 sealed class Catalog {public Dictionary<string,string> languages{get;set;}=new();public string[] enabled{get;set;}=["en"];public Dictionary<string,Dictionary<string,string>> strings{get;set;}=new();}
 static readonly Catalog Data=Load();
 static Catalog Load(){try{return JsonSerializer.Deserialize<Catalog>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory,"catalog.json")))??new();}catch{return new();}}
 public static string Language{get;private set;}="en";
 public static IReadOnlyDictionary<string,string> Languages=>Data.languages;
 public static string[] Enabled=>Data.enabled;
 public static void Set(string language){Language=Enabled.Contains(language)?language:"en";}
 public static string T(string key,params object[] args){var value=Data.strings.TryGetValue(Language,out var dict)&&dict.TryGetValue(key,out var text)?text:Data.strings.TryGetValue("en",out var english)&&english.TryGetValue(key,out var fallback)?fallback:key;for(int i=0;i<args.Length;i++)value=value.Replace("{"+i+"}",args[i]?.ToString()??"");return value;}
}
