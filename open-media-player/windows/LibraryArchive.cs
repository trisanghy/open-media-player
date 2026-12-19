using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace OpenMediaPlayer;
sealed partial class MainWindow
{
    static string ArchiveId(string location)=>Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(location)));
    List<Entry> ArchiveTracks()=>library.Concat(queue).Concat(history).Concat(prefs.Collections.SelectMany(x=>x.Entries))
        .Where(x=>x.Kind=="Music"&&x.Uri.IsFile&&File.Exists(x.Uri.LocalPath)).DistinctBy(x=>x.Location).ToList();
    async void ExportLibraryArchive(bool exportLyrics)
    {
        var owner=Application.Current.Windows.OfType<Window>().FirstOrDefault(w=>w.IsActive)??this;
        var dialog=new SaveFileDialog{Title=exportLyrics?L("Export lyrics","Xuất lời nhạc"):L("Export saved covers","Xuất ảnh bìa đã lưu"),
            FileName=exportLyrics?"OMP-Lyrics.zip":"OMP-Covers.zip",Filter="ZIP|*.zip",AddExtension=true,DefaultExt=".zip"};
        if(dialog.ShowDialog(owner)!=true)return;
        var tracks=ArchiveTracks();var selected=new Dictionary<string,SelectedLyric>(prefs.AutomaticLyrics);
        foreach(var pair in prefs.SelectedLyrics)selected[pair.Key]=pair.Value;
        var offsets=new Dictionary<string,double>(prefs.LyricOffsets);
        var temp=dialog.FileName+"."+Guid.NewGuid().ToString("N")+".tmp";
        try{
            int count=await Task.Run(()=>{
                int written=0;long total=0;var manifestTracks=new List<object>();var manifestFiles=new List<string>();
                using var zip=ZipFile.Open(temp,ZipArchiveMode.Create);
                foreach(var track in tracks){
                    try{
                        string id=ArchiveId(track.Location);string baseName=Path.GetFileNameWithoutExtension(track.Name);
                        baseName=string.Concat(baseName.Select(c=>Path.GetInvalidFileNameChars().Contains(c)||c=='/'||c=='\\'?'_':c)).Trim();
                        if(baseName.Length>90)baseName=baseName[..90];if(baseName.Length==0)baseName="Track";
                        if(exportLyrics){
                            string synced="",plain="";double dur=0;
                            if(selected.TryGetValue(track.Location,out var selection)){synced=selection.Result.Synced;plain=selection.Result.DisplayText;dur=selection.Result.Duration;if(!selection.Timed)synced="";}
                            if(synced.Length==0&&plain.Length==0){
                                foreach(var path in Library.Sidecars(track.Uri,".lrc",".txt")){if(new FileInfo(path).Length>512*1024)continue;var content=File.ReadAllText(path);if(Library.Lrc(content).Count>0)synced=content;else plain=content;if(synced.Length>0||plain.Length>0)break;}
                                if(synced.Length==0&&plain.Length==0){using var file=TagLib.File.Create(track.Uri.LocalPath);plain=file.Tag.Lyrics??"";dur=file.Properties.Duration.TotalSeconds;if(Library.Lrc(plain).Count>0){synced=plain;plain="";}}
                            }
                            var lines=Library.Lrc(synced);bool timed=lines.Count>0;var text=Library.CreditedLyrics(Library.ExportLyrics(lines,plain,timed,offsets.GetValueOrDefault(track.Location)),timed,dur);
                            if(text.Length==0||Encoding.UTF8.GetByteCount(text)>512*1024)continue;
                            var entry=zip.CreateEntry("lyrics/"+baseName+"-"+id[..12]+(timed?".lrc":".txt"));
                            using var writer=new StreamWriter(entry.Open(),new UTF8Encoding(false));writer.Write(text);written++;
                        }else{
                            byte[]? bytes=null;string title=track.Title,artist="",album="";
                            string? path=SongArtwork.EmbeddedSource(track.Location);
                            if(path!=null&&new FileInfo(path).Length<=32*1024*1024)bytes=File.ReadAllBytes(path);
                            try{using var tags=TagLib.File.Create(track.Uri.LocalPath);title=tags.Tag.Title??title;artist=string.Join(", ",tags.Tag.Performers);album=tags.Tag.Album??"";
                                if(bytes==null)bytes=tags.Tag.Pictures.FirstOrDefault(x=>x.Data.Data.Length<=32*1024*1024)?.Data.Data;
                            }catch{}
                            if(bytes==null)foreach(var side in Library.Sidecars(track.Uri,".jpg",".jpeg",".png")){if(new FileInfo(side).Length<=32*1024*1024){bytes=File.ReadAllBytes(side);break;}}
                            if(bytes==null||bytes.Length==0)continue;
                            using var input=new MemoryStream(bytes);var decoder=BitmapDecoder.Create(input,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
                            var frame=decoder.Frames[0];int width=frame.PixelWidth,height=frame.PixelHeight;if(width<=0||height<=0||width>8192||height>8192||(long)width*height>40_000_000)continue;
                            input.Position=0;var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;bitmap.StreamSource=input;bitmap.EndInit();bitmap.Freeze();
                            var encoder=new JpegBitmapEncoder{QualityLevel=98};encoder.Frames.Add(BitmapFrame.Create(bitmap));using var jpeg=new MemoryStream();encoder.Save(jpeg);
                            if(jpeg.Length>32*1024*1024||total+jpeg.Length>1024L*1024*1024)continue;
                            var name=id.ToLowerInvariant()+".jpg";var entry=zip.CreateEntry("covers/"+name,CompressionLevel.Fastest);
                            using(var output=entry.Open()){jpeg.Position=0;jpeg.CopyTo(output);}total+=jpeg.Length;written++;
                            manifestFiles.Add(name);manifestTracks.Add(new{id=id.ToLowerInvariant(),file=name,title,artist,album,filenameHint=baseName,width,height});
                        }
                    }catch(IOException){}catch(UnauthorizedAccessException){}catch(TagLib.CorruptFileException){}catch(TagLib.UnsupportedFormatException){}catch(NotSupportedException){}catch(FileFormatException){}
                }
                if(!exportLyrics){var manifest=zip.CreateEntry("manifest.json");using var output=manifest.Open();JsonSerializer.Serialize(output,new{format="OMP-cover-exchange-v1",files=manifestFiles.OrderBy(x=>x).ToArray(),tracks=manifestTracks});}
                return written;
            });
            File.Move(temp,dialog.FileName,true);PopupTheme.Show(owner,L("Exported: ","Đã xuất: ")+count,L("Library backup","Sao lưu thư viện"),MessageBoxButton.OK);
        }catch(Exception ex){PopupTheme.Show(owner,ex.Message,L("Library backup","Sao lưu thư viện"),MessageBoxButton.OK,MessageBoxImage.Error);}
        finally{try{File.Delete(temp);}catch{}}
    }
    async void ImportCoverArchive()
    {
        var owner=Application.Current.Windows.OfType<Window>().FirstOrDefault(w=>w.IsActive)??this;
        var dialog=new OpenFileDialog{Title=L("Restore saved covers","Khôi phục ảnh bìa"),Filter="ZIP|*.zip"};
        if(dialog.ShowDialog(owner)!=true)return;
        if(PopupTheme.Show(owner,L("Replace saved covers for matching local tracks? Media files are not modified.","Thay ảnh bìa đã lưu của bài nhạc khớp? Không sửa tệp media."),L("Restore covers","Khôi phục ảnh bìa"),MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return;
        var tracks=ArchiveTracks().ToDictionary(e=>ArchiveId(e.Location),e=>e.Location);
        try{
            int count=await Task.Run(()=>{
                using var zip=ZipFile.OpenRead(dialog.FileName);int done=0;long total=0;var seen=new HashSet<string>();
                if(zip.Entries.Count>20000)throw new InvalidDataException("Archive too large");
                foreach(var entry in zip.Entries){
                    string name=entry.FullName;
                    if(!System.Text.RegularExpressions.Regex.IsMatch(name,@"^covers/[a-fA-F0-9]{64}\.(png|jpg|jpeg|webp|heic|tiff|tif)$",System.Text.RegularExpressions.RegexOptions.IgnoreCase)||entry.Length<=0||entry.Length>32*1024*1024)continue;
                    string id=name.Substring(7,64).ToUpperInvariant();if(!tracks.TryGetValue(id,out string? location)||!seen.Add(id))continue;
                    if(total+entry.Length>1024L*1024*1024)break;total+=entry.Length;
                    try{
                        using var stream=entry.Open();using var memory=new MemoryStream();byte[] buffer=new byte[8192];int n;
                        while((n=stream.Read(buffer,0,buffer.Length))>0){if(memory.Length+n>32*1024*1024)throw new InvalidDataException("Cover exceeds limit");memory.Write(buffer,0,n);}
                        memory.Position=0;var decoder=BitmapDecoder.Create(memory,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
                        var frame=decoder.Frames[0];if(frame.PixelWidth<=0||frame.PixelHeight<=0||(long)frame.PixelWidth*frame.PixelHeight>40_000_000)continue;
                        memory.Position=0;var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;bitmap.DecodePixelWidth=1200;bitmap.StreamSource=memory;bitmap.EndInit();bitmap.Freeze();
                        if(SongArtwork.SaveManual(location,bitmap))done++;
                    }catch{}
                }
                return done;
            });
            if(current?.Kind=="Music"&&SongArtwork.Load(current.Location) is BitmapSource art)cover.Source=art;
            Render();PopupTheme.Show(owner,L("Restored: ","Đã khôi phục: ")+count,L("Library backup","Sao lưu thư viện"),MessageBoxButton.OK);
        }catch(Exception ex){PopupTheme.Show(owner,ex.Message,L("Library backup","Sao lưu thư viện"),MessageBoxButton.OK,MessageBoxImage.Error);}
    }
}
