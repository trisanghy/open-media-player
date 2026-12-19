using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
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
                int written=0;long total=0;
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
                            string? path=SongArtwork.EmbeddedSource(track.Location);if(path==null)continue;
                            long size=new FileInfo(path).Length;if(size<=0||size>16*1024*1024||total+size>1024L*1024*1024)continue;
                            zip.CreateEntryFromFile(path,"covers/"+id+".png",CompressionLevel.Fastest);total+=size;written++;
                        }
                    }catch(IOException){}catch(UnauthorizedAccessException){}catch(TagLib.CorruptFileException){}catch(TagLib.UnsupportedFormatException){}
                }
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
                    if(!System.Text.RegularExpressions.Regex.IsMatch(name,@"^covers/[A-F0-9]{64}\.png$")||entry.Length<=0||entry.Length>16*1024*1024)continue;
                    string id=name.Substring(7,64);if(!tracks.TryGetValue(id,out string? location)||!seen.Add(id))continue;
                    if(total+entry.Length>1024L*1024*1024)break;total+=entry.Length;
                    try{
                        using var stream=entry.Open();using var memory=new MemoryStream();byte[] buffer=new byte[8192];int n;
                        while((n=stream.Read(buffer,0,buffer.Length))>0){if(memory.Length+n>16*1024*1024)throw new InvalidDataException("Cover exceeds limit");memory.Write(buffer,0,n);}
                        memory.Position=0;var decoder=BitmapDecoder.Create(memory,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
                        var frame=decoder.Frames[0];if(frame.PixelWidth<=0||frame.PixelHeight<=0||(long)frame.PixelWidth*frame.PixelHeight>40_000_000)continue;
                        memory.Position=0;var bitmap=new BitmapImage();bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;bitmap.DecodePixelWidth=1200;bitmap.StreamSource=memory;bitmap.EndInit();bitmap.Freeze();
                        SongArtwork.SaveManual(location,bitmap);done++;
                    }catch{}
                }
                return done;
            });
            if(current?.Kind=="Music"&&SongArtwork.Load(current.Location) is BitmapSource art)cover.Source=art;
            Render();PopupTheme.Show(owner,L("Restored: ","Đã khôi phục: ")+count,L("Library backup","Sao lưu thư viện"),MessageBoxButton.OK);
        }catch(Exception ex){PopupTheme.Show(owner,ex.Message,L("Library backup","Sao lưu thư viện"),MessageBoxButton.OK,MessageBoxImage.Error);}
    }
}
