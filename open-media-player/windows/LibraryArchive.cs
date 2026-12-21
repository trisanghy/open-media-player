using System;
using System.IO;
using System.Linq;
using System.Collections.Generic;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using WImage = System.Windows.Controls.Image;

namespace OpenMediaPlayer;

internal record CoverZipPair(string Id, string OriginalEntry, string RestoredEntry);

internal static class CoverZipMatcher
{
    private static readonly Regex CoverEntryPattern = new(@"^covers/([a-fA-F0-9]{64})\.(png|jpg|jpeg|webp|bmp|tiff|tif)$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    public static bool IsSafeCoverEntryName(string name)
    {
        if (string.IsNullOrWhiteSpace(name) || name.Contains("..") || name.StartsWith('/') || name.StartsWith('\\'))
            return false;
        return CoverEntryPattern.IsMatch(name);
    }

    public static Dictionary<string, string> IndexZip(string zipPath)
    {
        var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        using var zip = ZipFile.OpenRead(zipPath);
        if (zip.Entries.Count > 20000) throw new InvalidDataException("Archive too large");
        foreach (var entry in zip.Entries)
        {
            if (entry.Length <= 0 || entry.Length > 32 * 1024 * 1024) continue;
            var m = CoverEntryPattern.Match(entry.FullName);
            if (!m.Success) continue;
            string id = m.Groups[1].Value.ToLowerInvariant();
            map.TryAdd(id, entry.FullName);
        }
        return map;
    }

    public static List<CoverZipPair> Match(string originalZip, string restoredZip)
    {
        var left = IndexZip(originalZip);
        var right = IndexZip(restoredZip);
        var result = new List<CoverZipPair>();
        foreach (var id in left.Keys.OrderBy(k => k, StringComparer.Ordinal))
            if (right.TryGetValue(id, out var rightEntry))
                result.Add(new CoverZipPair(id, left[id], rightEntry));
        return result;
    }

    public static BitmapSource? ReadEntryBitmap(string zipPath, string entryName, int maxWidth = 640)
    {
        if (!IsSafeCoverEntryName(entryName)) return null;
        using var zip = ZipFile.OpenRead(zipPath);
        var entry = zip.GetEntry(entryName);
        if (entry == null || entry.Length <= 0 || entry.Length > 32 * 1024 * 1024) return null;
        using var s = entry.Open();
        using var ms = new MemoryStream();
        var buf = new byte[16384];
        int n;
        while ((n = s.Read(buf, 0, buf.Length)) > 0)
        {
            if (ms.Length + n > 32 * 1024 * 1024) throw new InvalidDataException("Cover exceeds limit");
            ms.Write(buf, 0, n);
        }
        ms.Position = 0;
        var dec = BitmapDecoder.Create(ms, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
        if (dec.Frames.Count == 0) return null;
        var f = dec.Frames[0];
        if (f.PixelWidth <= 0 || f.PixelHeight <= 0 || (long)f.PixelWidth * f.PixelHeight > 40_000_000) return null;
        ms.Position = 0;
        var bmp = new BitmapImage();
        bmp.BeginInit();
        bmp.CacheOption = BitmapCacheOption.OnLoad;
        if (f.PixelWidth > maxWidth) bmp.DecodePixelWidth = maxWidth;
        bmp.StreamSource = ms;
        bmp.EndInit();
        bmp.Freeze();
        return bmp;
    }

    public static string SelectedPrompt(bool vietnamese, bool generativeOnly)
    {
        if (generativeOnly)
        {
            return vietnamese
                ? "Phục hồi từng ảnh bìa gốc trong gói OMP-cover-exchange-v1 bằng AI chỉnh sửa ảnh tạo sinh 100%. Giữ nguyên bố cục, nhân dạng, chữ, màu sắc và đúng mã ID 64 ký tự. Trả lại tệp ZIP hợp lệ gồm thư mục covers/ với đúng tên tệp gốc và manifest.json. Báo rõ ảnh lỗi hoặc chưa xử lý; không thay ảnh không liên quan."
                : "Restore each original cover in OMP-cover-exchange-v1 using 100% generative AI image editing. Preserve composition, identity, text, color and the exact 64-character ID. Return a valid ZIP containing covers/ with original filenames and manifest.json. Report unprocessed or failed items; never substitute unrelated artwork.";
        }
        return vietnamese
            ? "Phục hồi độ phân giải cao (thuật toán HD) từng ảnh bìa trong gói OMP-cover-exchange-v1. Giữ nguyên nội dung, tỷ lệ, chữ và đúng mã ID 64 ký tự trong covers/ kèm manifest.json. Trả ZIP hợp lệ và báo các ảnh thất bại nếu có."
            : "Restore each cover in OMP-cover-exchange-v1 using HD restoration/upscaling while preserving original artwork, typography, color and exact 64-character IDs under covers/ with manifest.json. Return a valid ZIP and report any failed items.";
    }

    public static string SelectedShortCommand(bool vietnamese, bool generativeOnly)
    {
        return vietnamese
            ? (generativeOnly ? "Áp dụng prompt AI 100% đính kèm cho toàn bộ covers/ trong OMP-Covers.zip và trả ZIP giữ nguyên manifest.json." : "Áp dụng prompt HD đính kèm cho toàn bộ covers/ trong OMP-Covers.zip và trả ZIP giữ nguyên manifest.json.")
            : (generativeOnly ? "Apply the attached 100% AI restoration prompt to all covers/ in OMP-Covers.zip and return a ZIP preserving manifest.json." : "Apply the attached HD restoration prompt to all covers/ in OMP-Covers.zip and return a ZIP preserving manifest.json.");
    }
}

sealed partial class MainWindow
{
    private string? lastExportedCoverZip;
    private string? lastExportedPromptTxt;

    static string ArchiveId(string location) => Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(location)));
    List<Entry> ArchiveTracks() => library.Concat(queue).Concat(history).Concat(prefs.Collections.SelectMany(x => x.Entries))
        .Where(x => x.Kind == "Music" && x.Uri.IsFile && File.Exists(x.Uri.LocalPath)).DistinctBy(x => x.Location).ToList();

    internal void CopyCoverPromptText()
    {
        bool vi = I18n.Language == "vi";
        bool ai = prefs.CoverPromptMode == "ai";
        string text = CoverZipMatcher.SelectedPrompt(vi, ai);
        try
        {
            string dir = Path.Combine(Path.GetTempPath(), "OpenMediaPlayer", "CoverExchange", Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            string file = Path.Combine(dir, "OMP-Cover-Prompt.txt");
            File.WriteAllText(file, text, new UTF8Encoding(false));
            lastExportedPromptTxt = file;
            Clipboard.SetText(text);
            status.Text = L("Cover restoration prompt copied", "Đã sao chép prompt phục hồi ảnh bìa");
        }
        catch (Exception ex) { status.Text = ex.Message; }
    }

    internal void CopyCoverShortCommand()
    {
        bool vi = I18n.Language == "vi";
        bool ai = prefs.CoverPromptMode == "ai";
        try
        {
            Clipboard.SetText(CoverZipMatcher.SelectedShortCommand(vi, ai));
            status.Text = L("Short command copied", "Đã sao chép lệnh ngắn");
        }
        catch (Exception ex) { status.Text = ex.Message; }
    }

    internal async void CopyAiCoverPackage(Window? owner = null)
    {
        owner ??= Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive) ?? this;
        var tracks = ArchiveTracks();
        if (tracks.Count == 0)
        {
            PopupTheme.Show(owner, L("No local music in library.", "Không có nhạc cục bộ trong thư viện."), L("Cover restoration", "Phục hồi ảnh bìa"));
            return;
        }
        string dir = Path.Combine(Path.GetTempPath(), "OpenMediaPlayer", "CoverExchange", Guid.NewGuid().ToString("N"));
        string zipPath = Path.Combine(dir, "OMP-Covers.zip");
        string promptPath = Path.Combine(dir, "OMP-Cover-Prompt.txt");
        try
        {
            Directory.CreateDirectory(dir);
            int count = await WriteCoverZipAsync(tracks, zipPath);
            if (count == 0)
            {
                PopupTheme.Show(owner, L("No saved or embedded covers found to export.", "Không tìm thấy ảnh bìa để xuất."), L("Cover restoration", "Phục hồi ảnh bìa"));
                return;
            }
            string prompt = CoverZipMatcher.SelectedPrompt(I18n.Language == "vi", prefs.CoverPromptMode == "ai");
            File.WriteAllText(promptPath, prompt, new UTF8Encoding(false));
            lastExportedCoverZip = zipPath;
            lastExportedPromptTxt = promptPath;
            var drop = new System.Collections.Specialized.StringCollection { zipPath, promptPath };
            Clipboard.SetFileDropList(drop);
            status.Text = L("Copied AI cover package ({0} covers)", "Đã sao chép gói ảnh bìa AI ({0} ảnh)").Replace("{0}", count.ToString());
            PopupTheme.Show(owner, L("Copied OMP-Covers.zip and OMP-Cover-Prompt.txt ({0} covers) to clipboard.", "Đã sao chép OMP-Covers.zip và OMP-Cover-Prompt.txt ({0} ảnh bìa) vào bộ nhớ tạm.").Replace("{0}", count.ToString()), L("Cover restoration", "Phục hồi ảnh bìa"));
        }
        catch (Exception ex)
        {
            PopupTheme.Show(owner, ex.Message, L("Cover restoration", "Phục hồi ảnh bìa"), MessageBoxButton.OK, MessageBoxImage.Error);
        }
    }

    internal void ShowLastCoverExportInExplorer()
    {
        string? target = lastExportedCoverZip ?? lastExportedPromptTxt;
        if (string.IsNullOrEmpty(target) || !File.Exists(target)) return;
        try { Process.Start(new ProcessStartInfo("explorer.exe") { Arguments = "/select,\"" + target + "\"", UseShellExecute = false }); } catch { }
    }

    private Task<int> WriteCoverZipAsync(List<Entry> tracks, string destinationZip)
    {
        return Task.Run(() =>
        {
            int written = 0; long total = 0;
            var manifestTracks = new List<object>();
            var manifestFiles = new List<string>();
            using var zip = ZipFile.Open(destinationZip, ZipArchiveMode.Create);
            foreach (var track in tracks)
            {
                try
                {
                    string id = ArchiveId(track.Location);
                    string baseName = Path.GetFileNameWithoutExtension(track.Name);
                    baseName = string.Concat(baseName.Select(c => Path.GetInvalidFileNameChars().Contains(c) || c == '/' || c == '\\' ? '_' : c)).Trim();
                    if (baseName.Length > 90) baseName = baseName[..90];
                    if (baseName.Length == 0) baseName = "Track";
                    byte[]? bytes = null; string title = track.Title, artist = "", album = "";
                    string? path = SongArtwork.EmbeddedSource(track.Location);
                    if (path != null && new FileInfo(path).Length <= 32 * 1024 * 1024) bytes = File.ReadAllBytes(path);
                    try
                    {
                        using var tags = TagLib.File.Create(track.Uri.LocalPath);
                        title = tags.Tag.Title ?? title;
                        artist = string.Join(", ", tags.Tag.Performers);
                        album = tags.Tag.Album ?? "";
                        if (bytes == null) bytes = tags.Tag.Pictures.FirstOrDefault(x => x.Data.Data.Length <= 32 * 1024 * 1024)?.Data.Data;
                    }
                    catch { }
                    if (bytes == null)
                        foreach (var side in Library.Sidecars(track.Uri, ".jpg", ".jpeg", ".png"))
                            if (new FileInfo(side).Length <= 32 * 1024 * 1024) { bytes = File.ReadAllBytes(side); break; }
                    if (bytes == null || bytes.Length == 0) continue;
                    using var input = new MemoryStream(bytes);
                    var decoder = BitmapDecoder.Create(input, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
                    var frame = decoder.Frames[0];
                    int width = frame.PixelWidth, height = frame.PixelHeight;
                    if (width <= 0 || height <= 0 || width > 8192 || height > 8192 || (long)width * height > 40_000_000) continue;
                    input.Position = 0;
                    var bitmap = new BitmapImage(); bitmap.BeginInit(); bitmap.CacheOption = BitmapCacheOption.OnLoad; bitmap.StreamSource = input; bitmap.EndInit(); bitmap.Freeze();
                    var encoder = new JpegBitmapEncoder { QualityLevel = 98 }; encoder.Frames.Add(BitmapFrame.Create(bitmap));
                    using var jpeg = new MemoryStream(); encoder.Save(jpeg);
                    if (jpeg.Length > 32 * 1024 * 1024 || total + jpeg.Length > 1024L * 1024 * 1024) continue;
                    var name = id.ToLowerInvariant() + ".jpg";
                    var entry = zip.CreateEntry("covers/" + name, CompressionLevel.Fastest);
                    using (var output = entry.Open()) { jpeg.Position = 0; jpeg.CopyTo(output); }
                    total += jpeg.Length; written++;
                    manifestFiles.Add(name);
                    manifestTracks.Add(new { id = id.ToLowerInvariant(), file = name, title, artist, album, filenameHint = baseName, width, height });
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                catch (TagLib.CorruptFileException) { }
                catch (TagLib.UnsupportedFormatException) { }
                catch (NotSupportedException) { }
                catch (FileFormatException) { }
            }
            var manifest = zip.CreateEntry("manifest.json");
            using (var output = manifest.Open())
                JsonSerializer.Serialize(output, new { format = "OMP-cover-exchange-v1", files = manifestFiles.OrderBy(x => x).ToArray(), tracks = manifestTracks });
            return written;
        });
    }

    async void ExportLibraryArchive(bool exportLyrics)
    {
        var owner = Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive) ?? this;
        var dialog = new SaveFileDialog
        {
            Title = exportLyrics ? L("Export lyrics", "Xuất lời nhạc") : L("Export saved covers", "Xuất ảnh bìa đã lưu"),
            FileName = exportLyrics ? "OMP-Lyrics.zip" : "OMP-Covers.zip",
            Filter = "ZIP|*.zip",
            AddExtension = true,
            DefaultExt = ".zip"
        };
        if (dialog.ShowDialog(owner) != true) return;
        var tracks = ArchiveTracks();
        var selected = new Dictionary<string, SelectedLyric>(prefs.AutomaticLyrics);
        foreach (var pair in prefs.SelectedLyrics) selected[pair.Key] = pair.Value;
        var offsets = new Dictionary<string, double>(prefs.LyricOffsets);
        var temp = dialog.FileName + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            int count;
            if (!exportLyrics)
            {
                count = await WriteCoverZipAsync(tracks, temp);
            }
            else
            {
                count = await Task.Run(() =>
                {
                    int written = 0;
                    using var zip = ZipFile.Open(temp, ZipArchiveMode.Create);
                    foreach (var track in tracks)
                    {
                        try
                        {
                            string id = ArchiveId(track.Location);
                            string baseName = Path.GetFileNameWithoutExtension(track.Name);
                            baseName = string.Concat(baseName.Select(c => Path.GetInvalidFileNameChars().Contains(c) || c == '/' || c == '\\' ? '_' : c)).Trim();
                            if (baseName.Length > 90) baseName = baseName[..90];
                            if (baseName.Length == 0) baseName = "Track";
                            string synced = "", plain = ""; double dur = 0;
                            if (selected.TryGetValue(track.Location, out var selection)) { synced = selection.Result.Synced; plain = selection.Result.DisplayText; dur = selection.Result.Duration; if (!selection.Timed) synced = ""; }
                            if (synced.Length == 0 && plain.Length == 0)
                            {
                                foreach (var path in Library.Sidecars(track.Uri, ".lrc", ".txt")) { if (new FileInfo(path).Length > 512 * 1024) continue; var content = File.ReadAllText(path); if (Library.Lrc(content).Count > 0) synced = content; else plain = content; if (synced.Length > 0 || plain.Length > 0) break; }
                                if (synced.Length == 0 && plain.Length == 0) { using var file = TagLib.File.Create(track.Uri.LocalPath); plain = file.Tag.Lyrics ?? ""; dur = file.Properties.Duration.TotalSeconds; if (Library.Lrc(plain).Count > 0) { synced = plain; plain = ""; } }
                            }
                            var lines = Library.Lrc(synced); bool timed = lines.Count > 0;
                            var text = Library.CreditedLyrics(Library.ExportLyrics(lines, plain, timed, offsets.GetValueOrDefault(track.Location)), timed, dur);
                            if (text.Length == 0 || Encoding.UTF8.GetByteCount(text) > 512 * 1024) continue;
                            var entry = zip.CreateEntry("lyrics/" + baseName + "-" + id[..12] + (timed ? ".lrc" : ".txt"));
                            using var writer = new StreamWriter(entry.Open(), new UTF8Encoding(false)); writer.Write(text); written++;
                        }
                        catch { }
                    }
                    return written;
                });
            }
            File.Move(temp, dialog.FileName, true);
            if (!exportLyrics) lastExportedCoverZip = dialog.FileName;
            PopupTheme.Show(owner, L("Exported: ", "Đã xuất: ") + count, L("Library backup", "Sao lưu thư viện"), MessageBoxButton.OK);
        }
        catch (Exception ex) { PopupTheme.Show(owner, ex.Message, L("Library backup", "Sao lưu thư viện"), MessageBoxButton.OK, MessageBoxImage.Error); }
        finally { try { File.Delete(temp); } catch { } }
    }

    async void ImportCoverArchive()
    {
        var owner = Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive) ?? this;
        var dialog = new OpenFileDialog { Title = L("Restore saved covers", "Khôi phục ảnh bìa"), Filter = "ZIP|*.zip" };
        if (dialog.ShowDialog(owner) != true) return;
        if (PopupTheme.Show(owner, L("Replace saved covers for matching local tracks? Media files are not modified.", "Thay ảnh bìa đã lưu của bài nhạc khớp? Không sửa tệp media."), L("Restore covers", "Khôi phục ảnh bìa"), MessageBoxButton.OKCancel) != MessageBoxResult.OK) return;
        var tracks = ArchiveTracks().ToDictionary(e => ArchiveId(e.Location), e => e.Location);
        try
        {
            int count = await Task.Run(() =>
            {
                using var zip = ZipFile.OpenRead(dialog.FileName); int done = 0; long total = 0; var seen = new HashSet<string>();
                if (zip.Entries.Count > 20000) throw new InvalidDataException("Archive too large");
                foreach (var entry in zip.Entries)
                {
                    string name = entry.FullName;
                    if (!CoverZipMatcher.IsSafeCoverEntryName(name) || entry.Length <= 0 || entry.Length > 32 * 1024 * 1024) continue;
                    string id = name.Substring(7, 64).ToUpperInvariant();
                    if (!tracks.TryGetValue(id, out string? location) || !seen.Add(id)) continue;
                    if (total + entry.Length > 1024L * 1024 * 1024) break;
                    total += entry.Length;
                    try
                    {
                        using var stream = entry.Open(); using var memory = new MemoryStream(); byte[] buffer = new byte[8192]; int n;
                        while ((n = stream.Read(buffer, 0, buffer.Length)) > 0) { if (memory.Length + n > 32 * 1024 * 1024) throw new InvalidDataException("Cover exceeds limit"); memory.Write(buffer, 0, n); }
                        memory.Position = 0; var decoder = BitmapDecoder.Create(memory, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
                        var frame = decoder.Frames[0]; if (frame.PixelWidth <= 0 || frame.PixelHeight <= 0 || (long)frame.PixelWidth * frame.PixelHeight > 40_000_000) continue;
                        memory.Position = 0; var bitmap = new BitmapImage(); bitmap.BeginInit(); bitmap.CacheOption = BitmapCacheOption.OnLoad; bitmap.DecodePixelWidth = 1200; bitmap.StreamSource = memory; bitmap.EndInit(); bitmap.Freeze();
                        if (SongArtwork.SaveManual(location, bitmap)) done++;
                    }
                    catch { }
                }
                return done;
            });
            if (current?.Kind == "Music" && SongArtwork.Load(current.Location) is BitmapSource art) cover.Source = art;
            Render();
            PopupTheme.Show(owner, L("Restored: ", "Đã khôi phục: ") + count, L("Library backup", "Sao lưu thư viện"), MessageBoxButton.OK);
        }
        catch (Exception ex) { PopupTheme.Show(owner, ex.Message, L("Library backup", "Sao lưu thư viện"), MessageBoxButton.OK, MessageBoxImage.Error); }
    }

    internal void ShowCoverZipComparison(Window? owner = null)
    {
        owner ??= Application.Current.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive) ?? this;
        var win = new Window
        {
            Title = L("Compare covers", "So sánh ảnh bìa"),
            Owner = owner,
            Width = 740,
            Height = 560,
            MinWidth = 560,
            MinHeight = 440,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ShowInTaskbar = false
        };
        var root = new DockPanel { Margin = new Thickness(18) };
        win.Content = root;

        string? origPath = null, restPath = null;
        var pairs = new List<CoverZipPair>();
        int index = 0;
        long loadGen = 0;

        var top = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
        DockPanel.SetDock(top, Dock.Top);
        var fileBar = new Grid();
        fileBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        fileBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        var origLabel = new TextBlock { Text = "—", Foreground = mutedInk, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 8, 0) };
        var restLabel = new TextBlock { Text = "—", Foreground = mutedInk, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0) };
        var statusLine = new TextBlock { Text = L("Choose two cover ZIPs to compare", "Chọn hai tệp ZIP ảnh bìa để đối chiếu"), Foreground = mutedInk, FontSize = 12, Margin = new Thickness(0, 8, 0, 0) };

        var leftImg = new WImage { Stretch = Stretch.Uniform };
        var rightImg = new WImage { Stretch = Stretch.Uniform };
        var leftDim = new TextBlock { Text = "—", Foreground = mutedInk, HorizontalAlignment = HorizontalAlignment.Center, FontSize = 11.5, Margin = new Thickness(0, 6, 0, 0) };
        var rightDim = new TextBlock { Text = "—", Foreground = mutedInk, HorizontalAlignment = HorizontalAlignment.Center, FontSize = 11.5, Margin = new Thickness(0, 6, 0, 0) };
        var posLabel = new TextBlock { Text = L("Choose two ZIPs to compare", "Chọn hai ZIP để đối chiếu"), Foreground = ink, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };

        Button? prevBtn = null, nextBtn = null;

        async Task LoadPreview()
        {
            long gen = ++loadGen;
            if (prevBtn != null) prevBtn.IsEnabled = index > 0 && pairs.Count > 0;
            if (nextBtn != null) nextBtn.IsEnabled = index + 1 < pairs.Count;
            if (pairs.Count == 0 || origPath == null || restPath == null)
            {
                leftImg.Source = null; rightImg.Source = null; leftDim.Text = "—"; rightDim.Text = "—";
                posLabel.Text = L("Choose two ZIPs to compare", "Chọn hai ZIP để đối chiếu");
                return;
            }
            var p = pairs[index];
            posLabel.Text = $"{index + 1} / {pairs.Count} · {p.Id[..Math.Min(12, p.Id.Length)]}";
            try
            {
                var (a, b) = await Task.Run(() => (CoverZipMatcher.ReadEntryBitmap(origPath, p.OriginalEntry), CoverZipMatcher.ReadEntryBitmap(restPath, p.RestoredEntry)));
                if (gen != loadGen) return;
                leftImg.Source = a; rightImg.Source = b;
                leftDim.Text = a != null ? $"{a.PixelWidth} × {a.PixelHeight} px" : "—";
                rightDim.Text = b != null ? $"{b.PixelWidth} × {b.PixelHeight} px" : "—";
            }
            catch (Exception ex) { if (gen == loadGen) statusLine.Text = ex.Message; }
        }

        async Task RebuildPairs()
        {
            if (origPath == null || restPath == null) return;
            statusLine.Text = L("Indexing cover ZIPs…", "Đang đọc danh sách ảnh bìa…");
            try
            {
                var matched = await Task.Run(() => CoverZipMatcher.Match(origPath, restPath));
                pairs = matched;
                index = 0;
                statusLine.Text = pairs.Count > 0
                    ? L("Matched {0} cover pairs.", "Khớp {0} cặp ảnh bìa.").Replace("{0}", pairs.Count.ToString())
                    : L("No matching 64-character cover IDs found between these two ZIPs.", "Không tìm thấy mã ảnh bìa 64 ký tự khớp giữa hai tệp ZIP.");
                await LoadPreview();
            }
            catch (Exception ex) { statusLine.Text = ex.Message; }
        }

        void Pick(bool original)
        {
            var dlg = new OpenFileDialog { Title = original ? L("Original ZIP", "ZIP gốc") : L("Restored ZIP", "ZIP mới"), Filter = "ZIP|*.zip" };
            if (dlg.ShowDialog(win) != true) return;
            if (original) { origPath = dlg.FileName; origLabel.Text = Path.GetFileName(dlg.FileName); }
            else { restPath = dlg.FileName; restLabel.Text = Path.GetFileName(dlg.FileName); }
            _ = RebuildPairs();
        }

        var leftPick = new StackPanel { Orientation = Orientation.Horizontal };
        leftPick.Children.Add(B(L("Original ZIP", "ZIP gốc"), () => Pick(true)));
        leftPick.Children.Add(origLabel);
        var rightPick = new StackPanel { Orientation = Orientation.Horizontal };
        rightPick.Children.Add(B(L("Restored ZIP", "ZIP mới"), () => Pick(false)));
        rightPick.Children.Add(restLabel);
        Grid.SetColumn(rightPick, 1);
        fileBar.Children.Add(leftPick); fileBar.Children.Add(rightPick);
        top.Children.Add(fileBar); top.Children.Add(statusLine);
        root.Children.Add(top);

        var nav = new Grid { Margin = new Thickness(0, 12, 0, 0) };
        nav.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        nav.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        nav.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        prevBtn = B(L("Previous", "Trước"), () => { if (index > 0) { index--; _ = LoadPreview(); } });
        nextBtn = B(L("Next", "Sau"), () => { if (index + 1 < pairs.Count) { index++; _ = LoadPreview(); } });
        prevBtn.IsEnabled = false; nextBtn.IsEnabled = false;
        Grid.SetColumn(posLabel, 1); Grid.SetColumn(nextBtn, 2);
        nav.Children.Add(prevBtn); nav.Children.Add(posLabel); nav.Children.Add(nextBtn);
        DockPanel.SetDock(nav, Dock.Bottom);
        root.Children.Add(nav);

        var compare = new Grid();
        compare.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        compare.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(14) });
        compare.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        StackPanel Pane(string label, WImage img, TextBlock dim)
        {
            var sp = new StackPanel();
            sp.Children.Add(new TextBlock { Text = label, FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 6), Foreground = ink });
            sp.Children.Add(new Border { Background = panel, BorderBrush = outline, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10), Height = 320, Padding = new Thickness(6), Child = img });
            sp.Children.Add(dim);
            return sp;
        }
        var pLeft = Pane(L("Original", "Bản gốc"), leftImg, leftDim);
        var pRight = Pane(L("Restored", "Bản phục hồi"), rightImg, rightDim);
        Grid.SetColumn(pRight, 2);
        compare.Children.Add(pLeft); compare.Children.Add(pRight);
        root.Children.Add(compare);

        PopupTheme.Apply(win);
        win.ShowDialog();
    }
}
