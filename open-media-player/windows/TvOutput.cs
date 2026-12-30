using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using LibVLCSharp.WPF;
using Microsoft.Win32;
using WImage = System.Windows.Controls.Image;

namespace OpenMediaPlayer;

internal record MonitorDisplayInfo(string DeviceName, string FriendlyName, Rect BoundsDip, Rect WorkAreaDip, bool Primary, double DpiScaleX, double DpiScaleY);

internal static class MonitorGeometry
{
    [StructLayout(LayoutKind.Sequential)]
    private struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MONITORINFOEX
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string szDevice;
    }

    private delegate bool MonitorEnumProc(IntPtr hMonitor, IntPtr hdcMonitor, ref RECT lprcMonitor, IntPtr dwData);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr lprcClip, MonitorEnumProc lpfnEnum, IntPtr dwData);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX lpmi);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint dwFlags);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);

    private const uint MONITOR_DEFAULTTONEAREST = 2;
    private const uint MONITORINFOF_PRIMARY = 1;

    private static (double sx, double sy) MonitorDpiScale(IntPtr hMonitor)
    {
        try
        {
            if (GetDpiForMonitor(hMonitor, 0, out uint dx, out uint dy) == 0 && dx >= 48 && dy >= 48)
                return (dx / 96.0, dy / 96.0);
        }
        catch { }
        return (1.0, 1.0);
    }

    public static List<MonitorDisplayInfo> AllDisplays()
    {
        var list = new List<MonitorDisplayInfo>();
        if (!OperatingSystem.IsWindows())
        {
            list.Add(new MonitorDisplayInfo("DISPLAY1", "Display 1", new Rect(0, 0, 1920, 1080), new Rect(0, 0, 1920, 1040), true, 1, 1));
            return list;
        }
        int index = 0;
        try
        {
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr hMon, IntPtr _, ref RECT _, IntPtr _) =>
            {
                var info = new MONITORINFOEX { cbSize = Marshal.SizeOf<MONITORINFOEX>() };
                if (GetMonitorInfo(hMon, ref info))
                {
                    index++;
                    var (sx, sy) = MonitorDpiScale(hMon);
                    var bounds = new Rect(
                        info.rcMonitor.Left / sx,
                        info.rcMonitor.Top / sy,
                        Math.Max(1, (info.rcMonitor.Right - info.rcMonitor.Left) / sx),
                        Math.Max(1, (info.rcMonitor.Bottom - info.rcMonitor.Top) / sy));
                    var work = new Rect(
                        info.rcWork.Left / sx,
                        info.rcWork.Top / sy,
                        Math.Max(1, (info.rcWork.Right - info.rcWork.Left) / sx),
                        Math.Max(1, (info.rcWork.Bottom - info.rcWork.Top) / sy));
                    bool primary = (info.dwFlags & MONITORINFOF_PRIMARY) != 0;
                    string label = $"Display {index}" + (primary ? " (Primary)" : "") + $" · {Math.Round(bounds.Width * sx)}×{Math.Round(bounds.Height * sy)}";
                    list.Add(new MonitorDisplayInfo(info.szDevice, label, bounds, work, primary, sx, sy));
                }
                return true;
            }, IntPtr.Zero);
        }
        catch { }
        if (list.Count == 0)
        {
            var wa = SystemParameters.WorkArea;
            list.Add(new MonitorDisplayInfo("PRIMARY", "Display 1", new Rect(0, 0, SystemParameters.PrimaryScreenWidth, SystemParameters.PrimaryScreenHeight), wa, true, 1, 1));
        }
        return list;
    }

    public static string? CurrentDeviceName(Window window)
    {
        if (!OperatingSystem.IsWindows()) return null;
        try
        {
            var hwnd = new WindowInteropHelper(window).Handle;
            if (hwnd == IntPtr.Zero && window.Owner != null)
                hwnd = new WindowInteropHelper(window.Owner).Handle;
            if (hwnd == IntPtr.Zero) return null;
            var hMon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
            if (hMon == IntPtr.Zero) return null;
            var info = new MONITORINFOEX { cbSize = Marshal.SizeOf<MONITORINFOEX>() };
            return GetMonitorInfo(hMon, ref info) ? info.szDevice : null;
        }
        catch { return null; }
    }

    public static Rect WorkAreaFor(Window window)
    {
        if (OperatingSystem.IsWindows())
        {
            var dev = CurrentDeviceName(window);
            if (dev != null)
            {
                var found = AllDisplays().FirstOrDefault(d => d.DeviceName == dev);
                if (found != null) return found.WorkAreaDip;
            }
        }
        return SystemParameters.WorkArea;
    }

    public static Rect ClampRect(Rect rect, Rect workArea)
    {
        double w = Math.Min(Math.Max(200, rect.Width), Math.Max(200, workArea.Width));
        double h = Math.Min(Math.Max(150, rect.Height), Math.Max(150, workArea.Height));
        double left = Math.Clamp(rect.Left, workArea.Left, Math.Max(workArea.Left, workArea.Right - w));
        double top = Math.Clamp(rect.Top, workArea.Top, Math.Max(workArea.Top, workArea.Bottom - h));
        return new Rect(left, top, w, h);
    }

    public static Rect RecoverPlacement(Rect saved, IReadOnlyList<Rect> workAreas)
    {
        if (workAreas.Count == 0) return saved;
        foreach (var area in workAreas)
        {
            var inter = Rect.Intersect(saved, area);
            if (!inter.IsEmpty && inter.Width >= 80 && inter.Height >= 60)
                return ClampRect(saved, area);
        }
        return ClampRect(saved, workAreas[0]);
    }
}

internal record TvReceiverStateSnapshot(
    string TrackId,
    bool IsMusic,
    string Title,
    string Artist,
    double Elapsed,
    double Duration,
    bool Playing,
    double Speed,
    double Offset,
    IReadOnlyList<Lyric> Lyrics,
    string PlainLyrics,
    string CoverId,
    double[] Bands,
    string AudioFilePath,
    string AudioMime,
    double Volume,
    bool Shuffle,
    string Repeat,
    bool CanSeek);

internal sealed class LanTvReceiverServer : IDisposable
{
    public const int DefaultPort = 51788;
    private readonly object gate = new();
    private TcpListener? listener;
    private CancellationTokenSource? cts;
    private int activeConnections;
    private int activeAudioRequests;
    private int authFailures;
    private DateTime authFailureWindow = DateTime.UtcNow;
    private long lastControlTicks;
    private string audioTrackId = "";
    private string audioKey = "";
    private string cachedCoverId = "";
    private string cachedCoverBase64 = "";
    private long lastSpectrumRequestTicks;
    private readonly Func<TvReceiverStateSnapshot> getState;
    private readonly Func<string?> getCoverBase64;
    private readonly Func<string, double?, bool> onControl;

    public string Address { get; private set; } = "";
    public string Code { get; private set; } = "";
    public string Token { get; private set; } = "";
    public string Status { get; private set; } = "";
    public bool IsRunning => listener != null;
    public bool SpectrumLeaseActive => (Stopwatch.GetTimestamp() - Interlocked.Read(ref lastSpectrumRequestTicks)) < Stopwatch.Frequency * 2;

    public LanTvReceiverServer(Func<TvReceiverStateSnapshot> getState, Func<string?> getCoverBase64, Func<string, double?, bool> onControl)
    {
        this.getState = getState;
        this.getCoverBase64 = getCoverBase64;
        this.onControl = onControl;
    }

    public static string? FindPrivateLanIPv4()
    {
        string? fallback = null;
        try
        {
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
                var props = ni.GetIPProperties();
                bool hasGateway = props.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !IPAddress.Any.Equals(g.Address));
                foreach (var ua in props.UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var b = ua.Address.GetAddressBytes();
                    bool priv = b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
                    if (!priv) continue;
                    string ip = ua.Address.ToString();
                    if (hasGateway) return ip;
                    fallback ??= ip;
                }
            }
        }
        catch { }
        return fallback;
    }

    public static string GeneratePin() => RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6", CultureInfo.InvariantCulture);
    public static string GenerateToken() => Guid.NewGuid().ToString("D") + Guid.NewGuid().ToString("D");

    public static string? AudioMimeForPath(string path)
    {
        return Path.GetExtension(path).ToLowerInvariant() switch
        {
            ".mp3" => "audio/mpeg",
            ".m4a" => "audio/mp4",
            ".aac" => "audio/aac",
            ".wav" => "audio/wav",
            ".ogg" or ".oga" or ".opus" => "audio/ogg",
            ".flac" => "audio/flac",
            _ => null
        };
    }

    public bool Start(string? savedPin, string? savedToken, out string pin, out string token, IPAddress? bindAddress = null, int port = DefaultPort)
    {
        Stop();
        IPAddress? addr = bindAddress;
        if (addr == null)
        {
            var ip = FindPrivateLanIPv4();
            if (ip == null || !IPAddress.TryParse(ip, out addr))
            {
                Status = "No private LAN IPv4 address found / Không tìm thấy IP mạng nội bộ";
                pin = "";
                token = "";
                return false;
            }
        }

        Code = !string.IsNullOrEmpty(savedPin) && savedPin.Length == 6 && savedPin.All(char.IsAsciiDigit)
            ? savedPin : GeneratePin();
        Token = !string.IsNullOrEmpty(savedToken) && savedToken.Length == 72
            ? savedToken : GenerateToken();
        pin = Code;
        token = Token;

        lock (gate)
        {
            authFailures = 0;
            authFailureWindow = DateTime.UtcNow;
            lastControlTicks = 0;
            audioTrackId = "";
            audioKey = "";
            cachedCoverId = "";
            cachedCoverBase64 = "";
        }

        try
        {
            var tcp = new TcpListener(addr, port);
            tcp.Start(16);
            int actualPort = ((IPEndPoint)tcp.LocalEndpoint).Port;
            listener = tcp;
            cts = new CancellationTokenSource();
            Address = $"http://{addr}:{actualPort}";
            Status = "Open this address on TV / Mở địa chỉ này trên TV";
            var ct = cts.Token;
            _ = Task.Run(() => AcceptLoop(tcp, ct), ct);
            return true;
        }
        catch (Exception ex)
        {
            Stop();
            Status = $"TV Receiver port {port}: {ex.Message}";
            return false;
        }
    }

    public void Stop()
    {
        try { cts?.Cancel(); } catch { }
        try { listener?.Stop(); } catch { }
        try { cts?.Dispose(); } catch { }
        cts = null;
        listener = null;
        Address = "";
        Code = "";
        Token = "";
        Status = "";
        lock (gate)
        {
            audioTrackId = "";
            audioKey = "";
            cachedCoverId = "";
            cachedCoverBase64 = "";
        }
    }

    public void Dispose() => Stop();

    private async Task AcceptLoop(TcpListener tcp, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            TcpClient client;
            try { client = await tcp.AcceptTcpClientAsync(ct); }
            catch { break; }
            if (Interlocked.Increment(ref activeConnections) > 12)
            {
                Interlocked.Decrement(ref activeConnections);
                try { client.Close(); } catch { }
                continue;
            }
            _ = Task.Run(() => HandleClient(client, ct), ct);
        }
    }

    private async Task HandleClient(TcpClient client, CancellationToken ct)
    {
        using var _ = client;
        try
        {
            client.ReceiveTimeout = 8000;
            client.SendTimeout = 10000;
            using var stream = client.GetStream();
            using var readCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            readCts.CancelAfter(TimeSpan.FromSeconds(8));
            var buf = new byte[8192];
            int total = 0;
            int headerEnd = -1;
            while (total < buf.Length)
            {
                int n = await stream.ReadAsync(buf.AsMemory(total, buf.Length - total), readCts.Token);
                if (n <= 0) break;
                total += n;
                headerEnd = FindHeaderEnd(buf, total);
                if (headerEnd >= 0) break;
            }
            if (headerEnd < 0) return;

            string raw = Encoding.UTF8.GetString(buf, 0, headerEnd);
            string[] lines = raw.Split("\r\n", StringSplitOptions.None);
            string[] first = lines.Length > 0 ? lines[0].Split(' ') : Array.Empty<string>();
            if (first.Length < 3) return;
            string method = first[0];
            string path = first[1];
            int qIdx = path.IndexOf('?');
            if (qIdx >= 0) path = path[..qIdx];

            string suppliedToken = "";
            string? rangeHeader = null;
            for (int i = 1; i < lines.Length; i++)
            {
                if (lines[i].StartsWith("x-omp-token:", StringComparison.OrdinalIgnoreCase))
                    suppliedToken = lines[i][12..].Trim();
                else if (lines[i].StartsWith("range:", StringComparison.OrdinalIgnoreCase))
                    rangeHeader = lines[i][6..].Trim();
            }

            if (method == "GET" && path == "/")
            {
                await SendAsync(stream, Encoding.UTF8.GetBytes(ReceiverHtmlPage), "text/html; charset=utf-8", "200 OK", ct);
                return;
            }

            if (method == "POST" && path.StartsWith("/pair/", StringComparison.Ordinal))
            {
                string suppliedPin = path[6..];
                string respBody;
                string respStatus;
                lock (gate)
                {
                    if ((DateTime.UtcNow - authFailureWindow).TotalSeconds > 60)
                    {
                        authFailures = 0;
                        authFailureWindow = DateTime.UtcNow;
                    }
                    if (authFailures >= 8)
                    {
                        respBody = "Retry after one minute";
                        respStatus = "429 Too Many Requests";
                    }
                    else if (!string.IsNullOrEmpty(Code) && FixedTimeEquals(suppliedPin, Code))
                    {
                        authFailures = 0;
                        respBody = Token;
                        respStatus = "200 OK";
                    }
                    else
                    {
                        authFailures++;
                        respBody = "Invalid code";
                        respStatus = "403 Forbidden";
                    }
                }
                await SendAsync(stream, Encoding.UTF8.GetBytes(respBody), "text/plain; charset=utf-8", respStatus, ct);
                return;
            }

            if ((method == "GET" || method == "HEAD") && path.StartsWith("/audio/", StringComparison.Ordinal))
            {
                var snap = getState();
                var audio = ResolveAudio(snap);
                if (string.IsNullOrEmpty(Token) || audio == null || !FixedTimeEquals(path, "/audio/" + Token + "/" + audio.Value.Key))
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Pair first or select a supported song"), "text/plain; charset=utf-8", "403 Forbidden", ct);
                    return;
                }
                if (Interlocked.Increment(ref activeAudioRequests) > 4)
                {
                    Interlocked.Decrement(ref activeAudioRequests);
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Too many audio connections"), "text/plain; charset=utf-8", "429 Too Many Requests", ct);
                    return;
                }
                try { await ServeAudioAsync(stream, audio.Value.Path, audio.Value.Mime, audio.Value.Key, method, rangeHeader, ct); }
                finally { Interlocked.Decrement(ref activeAudioRequests); }
                return;
            }

            if (string.IsNullOrEmpty(Token) || !FixedTimeEquals(suppliedToken, Token))
            {
                await SendAsync(stream, Encoding.UTF8.GetBytes("Pair first"), "text/plain; charset=utf-8", "401 Unauthorized", ct);
                return;
            }

            if (method == "POST" && path.StartsWith("/control/", StringComparison.Ordinal))
            {
                var parts = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length is < 2 or > 3)
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Invalid command"), "text/plain; charset=utf-8", "400 Bad Request", ct);
                    return;
                }
                var snap = getState();
                if (!snap.IsMusic)
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("No music"), "text/plain; charset=utf-8", "409 Conflict", ct);
                    return;
                }
                long nowTicks = Stopwatch.GetTimestamp();
                lock (gate)
                {
                    if ((nowTicks - lastControlTicks) < (long)(Stopwatch.Frequency * 0.07))
                    {
                        // throttled
                        nowTicks = -1;
                    }
                    else
                    {
                        lastControlTicks = nowTicks;
                    }
                }
                if (nowTicks < 0)
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Slow down"), "text/plain; charset=utf-8", "429 Too Many Requests", ct);
                    return;
                }
                string cmd = parts[1];
                double? val = parts.Length == 3 && double.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out var parsed) && double.IsFinite(parsed) ? parsed : null;
                if (cmd is "play" or "pause" or "next" or "previous" or "shuffle" or "repeat" && parts.Length != 2)
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Invalid command"), "text/plain; charset=utf-8", "400 Bad Request", ct);
                    return;
                }
                if (cmd is "seek" or "volume" && !val.HasValue)
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Invalid value"), "text/plain; charset=utf-8", "400 Bad Request", ct);
                    return;
                }
                if (cmd == "seek" && (!snap.CanSeek || !double.IsFinite(snap.Duration) || snap.Duration <= 0))
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Cannot seek"), "text/plain; charset=utf-8", "409 Conflict", ct);
                    return;
                }
                if (cmd is not ("play" or "pause" or "next" or "previous" or "shuffle" or "repeat" or "seek" or "volume"))
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("Unknown command"), "text/plain; charset=utf-8", "404 Not Found", ct);
                    return;
                }
                bool ok = onControl(cmd, val);
                await SendAsync(stream, Encoding.UTF8.GetBytes(ok ? "OK" : "Conflict"), "text/plain; charset=utf-8", ok ? "200 OK" : "409 Conflict", ct);
                return;
            }

            if (method != "GET")
            {
                await SendAsync(stream, Encoding.UTF8.GetBytes("Method not allowed"), "text/plain; charset=utf-8", "405 Method Not Allowed", ct);
                return;
            }

            if (path == "/cover")
            {
                var snap = getState();
                if (!snap.IsMusic || string.IsNullOrEmpty(snap.CoverId))
                {
                    await SendAsync(stream, Encoding.UTF8.GetBytes("No cover"), "text/plain; charset=utf-8", "404 Not Found", ct);
                    return;
                }
                string data;
                lock (gate)
                {
                    if (cachedCoverId != snap.CoverId)
                    {
                        cachedCoverId = snap.CoverId;
                        cachedCoverBase64 = getCoverBase64() ?? "";
                    }
                    data = cachedCoverBase64;
                }
                await SendAsync(stream, Encoding.UTF8.GetBytes(data), "text/plain; charset=utf-8", "200 OK", ct);
                return;
            }

            if (path == "/state")
            {
                Interlocked.Exchange(ref lastSpectrumRequestTicks, Stopwatch.GetTimestamp());
                var snap = getState();
                var audio = ResolveAudio(snap);
                double Safe(double v) => double.IsFinite(v) ? v : 0;
                var rows = snap.IsMusic ? snap.Lyrics.Take(2000).Select(r => new { t = Safe(r.Seconds), text = r.Text }).ToArray() : Array.Empty<object>();
                var payload = new
                {
                    track = snap.IsMusic ? snap.TrackId : "",
                    music = snap.IsMusic,
                    title = snap.IsMusic ? snap.Title : "",
                    artist = snap.IsMusic ? snap.Artist : "",
                    elapsed = Safe(snap.Elapsed),
                    duration = Safe(snap.Duration),
                    playing = snap.IsMusic && snap.Playing,
                    speed = Safe(snap.Speed),
                    offset = Safe(snap.Offset),
                    lyrics = rows,
                    plain = snap.IsMusic ? (snap.PlainLyrics.Length > 30000 ? snap.PlainLyrics[..30000] : snap.PlainLyrics) : "",
                    cover = snap.IsMusic ? snap.CoverId : "",
                    bands = snap.IsMusic ? snap.Bands : Array.Empty<double>(),
                    audio = audio?.Key ?? "",
                    volume = Safe(snap.Volume),
                    shuffle = snap.Shuffle,
                    repeat = snap.Repeat,
                    canSeek = snap.IsMusic && snap.CanSeek
                };
                byte[] json = JsonSerializer.SerializeToUtf8Bytes(payload);
                await SendAsync(stream, json, "application/json; charset=utf-8", "200 OK", ct);
                return;
            }

            await SendAsync(stream, Encoding.UTF8.GetBytes("Not found"), "text/plain; charset=utf-8", "404 Not Found", ct);
        }
        catch { }
        finally
        {
            Interlocked.Decrement(ref activeConnections);
        }
    }

    private (string Path, string Mime, string Key)? ResolveAudio(TvReceiverStateSnapshot snap)
    {
        if (!snap.IsMusic || string.IsNullOrEmpty(snap.AudioFilePath) || string.IsNullOrEmpty(snap.AudioMime) || !File.Exists(snap.AudioFilePath))
        {
            lock (gate) { audioTrackId = ""; audioKey = ""; }
            return null;
        }
        lock (gate)
        {
            if (audioTrackId != snap.TrackId)
            {
                audioTrackId = snap.TrackId;
                audioKey = Guid.NewGuid().ToString("D");
            }
            return (snap.AudioFilePath, snap.AudioMime, audioKey);
        }
    }

    private async Task ServeAudioAsync(NetworkStream stream, string filePath, string mime, string expectedKey, string method, string? rangeHeader, CancellationToken ct)
    {
        if (!File.Exists(filePath))
        {
            await SendAsync(stream, Array.Empty<byte>(), "text/plain", "404 Not Found", ct);
            return;
        }
        using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 65536, true);
        long total = fs.Length;
        if (total <= 0)
        {
            await SendAsync(stream, Array.Empty<byte>(), "text/plain", "404 Not Found", ct);
            return;
        }
        long start = 0, end = total - 1;
        bool partial = false;
        if (!string.IsNullOrEmpty(rangeHeader))
        {
            bool valid = rangeHeader.StartsWith("bytes=", StringComparison.OrdinalIgnoreCase) && !rangeHeader.Contains(',');
            if (valid)
            {
                var raw = rangeHeader[6..].Split('-');
                valid = raw.Length == 2;
                if (valid)
                {
                    if (string.IsNullOrEmpty(raw[0]))
                    {
                        if (long.TryParse(raw[1], NumberStyles.None, CultureInfo.InvariantCulture, out long suffix) && suffix > 0)
                            start = total - Math.Min(suffix, total);
                        else valid = false;
                    }
                    else if (long.TryParse(raw[0], NumberStyles.None, CultureInfo.InvariantCulture, out long first) && first < total)
                    {
                        start = first;
                        if (!string.IsNullOrEmpty(raw[1]))
                        {
                            if (long.TryParse(raw[1], NumberStyles.None, CultureInfo.InvariantCulture, out long last) && last >= first)
                                end = Math.Min(last, total - 1);
                            else valid = false;
                        }
                    }
                    else valid = false;
                }
            }
            if (!valid || start > end)
            {
                string h416 = $"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{total}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                await stream.WriteAsync(Encoding.ASCII.GetBytes(h416), ct);
                return;
            }
            partial = true;
        }

        long length = end - start + 1;
        string header = $"HTTP/1.1 {(partial ? "206 Partial Content" : "200 OK")}\r\nContent-Type: {mime}\r\nContent-Length: {length}\r\nAccept-Ranges: bytes\r\n" +
            (partial ? $"Content-Range: bytes {start}-{end}/{total}\r\n" : "") +
            "Cache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n";
        await stream.WriteAsync(Encoding.ASCII.GetBytes(header), ct);
        if (method == "HEAD") return;

        fs.Seek(start, SeekOrigin.Begin);
        var chunk = new byte[65536];
        long remaining = length;
        while (remaining > 0 && !ct.IsCancellationRequested)
        {
            lock (gate) { if (audioKey != expectedKey) return; }
            int toRead = (int)Math.Min(remaining, chunk.Length);
            int read = await fs.ReadAsync(chunk.AsMemory(0, toRead), ct);
            if (read <= 0) break;
            await stream.WriteAsync(chunk.AsMemory(0, read), ct);
            remaining -= read;
        }
    }

    private static async Task SendAsync(NetworkStream stream, byte[] body, string contentType, string status, CancellationToken ct)
    {
        string header = $"HTTP/1.1 {status}\r\nContent-Type: {contentType}\r\nContent-Length: {body.Length}\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n";
        var hBytes = Encoding.ASCII.GetBytes(header);
        await stream.WriteAsync(hBytes, ct);
        if (body.Length > 0) await stream.WriteAsync(body, ct);
    }

    private static int FindHeaderEnd(byte[] buf, int len)
    {
        for (int i = 0; i <= len - 4; i++)
            if (buf[i] == '\r' && buf[i + 1] == '\n' && buf[i + 2] == '\r' && buf[i + 3] == '\n')
                return i;
        return -1;
    }

    private static bool FixedTimeEquals(string a, string b)
    {
        var ba = Encoding.UTF8.GetBytes(a);
        var bb = Encoding.UTF8.GetBytes(b);
        return ba.Length == bb.Length && CryptographicOperations.FixedTimeEquals(ba, bb);
    }

    private const string ReceiverHtmlPage = """
<!doctype html><html lang="vi"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Open Media Player TV</title>
<style>
*{box-sizing:border-box}html,body{margin:0;width:100%;height:100%;overflow:hidden}body{background:#15171e;color:#f6f5f8;font-family:Arial,sans-serif;-webkit-font-smoothing:antialiased}
#bg{position:fixed;top:-8%;left:-8%;right:-8%;bottom:-8%;background-position:center;background-size:cover;filter:blur(64px);-webkit-filter:blur(64px);opacity:.22;pointer-events:none}
#shade{position:fixed;top:0;left:0;right:0;bottom:0;background:radial-gradient(ellipse at 18% 12%,rgba(106,113,154,.22),transparent 58%),linear-gradient(135deg,rgba(12,15,22,.12),rgba(12,14,20,.55));pointer-events:none}
#pair{position:relative;height:100%;display:flex;align-items:center;justify-content:center;padding:4vw}
.pair-card{width:42vw;max-width:720px;min-width:320px;text-align:center;padding:5vh 4vw;background:#20232c;border:1px solid #3b3e49;border-radius:24px;box-shadow:0 18px 70px rgba(0,0,0,.28)}
.eyebrow{font-size:13px;letter-spacing:3px;color:#aab1c5;text-transform:uppercase}
.pair-card h1{font-size:2.6vw;font-weight:500;letter-spacing:-.04em;margin:14px 0 9px}.pair-card p{font-size:1.15vw;line-height:1.6;color:#aeb2bf;margin:0 0 3vh}
#pin{display:block;width:100%;height:8.5vh;min-height:46px;background:#151821;color:#fff;border:1px solid #444856;border-radius:12px;font:500 3vw monospace;letter-spacing:.22em;text-align:center;padding-left:.22em;outline:none}
#pin:focus,button:focus{border-color:#c4cdeb;box-shadow:0 0 0 3px rgba(184,196,237,.28);outline:none}
button{font:inherit;cursor:pointer;border:1px solid #555b6c;background:#262a36;color:#f6f5f8;border-radius:10px;padding:8px 14px}
#join{display:block;width:100%;min-height:42px;height:6.7vh;margin-top:14px;border-radius:11px;background:#c4cbe3;color:#1c2231;font-size:1.25vw;font-weight:600;border-color:transparent}
#err{min-height:1.5em;margin:12px 0 3px;color:#e2b8ad;font-size:1vw}#hint{color:#9298a7;font-size:.95vw;margin-top:8px}
#main{display:none;position:relative;height:100vh}
#art{position:absolute;left:6vw;top:3vh;bottom:16vh;width:32vw;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center}
#artwork{position:relative;width:43vh;height:43vh;max-width:32vw;max-height:43vh;background:#272b35;border-radius:14px;overflow:hidden;box-shadow:0 14px 50px rgba(0,0,0,.25)}
#cover{display:block;width:100%;height:100%;object-fit:contain;opacity:0;transition:opacity .4s ease}#cover.ready{opacity:1}
#note{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;color:#8b91a0;font-size:6vw;pointer-events:none}
#title{font-weight:600;font-size:2.35vw;line-height:1.2;max-width:100%;margin:2vh 0 6px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
#artist{color:#b3b4c0;font-size:1.35vw;line-height:1.35}
#msg{color:#9298a7;font-size:1vw;margin-top:8px}
#lyricsWrap{position:absolute;left:42vw;right:5vw;top:6vh;bottom:18vh;overflow:hidden;mask-image:linear-gradient(transparent,black 12%,black 88%,transparent)}
#lyrics{position:relative;transition:transform .35s cubic-bezier(.2,.8,.2,1);padding:20vh 0}
.line{font-size:2vw;line-height:1.55;margin:12px 0;color:rgba(246,245,248,.42);transition:color .25s,transform .25s}
.line.active{color:#fff;font-weight:600;transform:scale(1.03);transform-origin:left center}
#plain{white-space:pre-wrap;font-size:1.6vw;line-height:1.6;color:rgba(246,245,248,.82);padding:2vh 0}
#spec{position:absolute;left:6vw;right:6vw;bottom:9vh;height:7vh;width:88vw;pointer-events:none}
#bar{position:absolute;left:6vw;right:6vw;bottom:2.5vh;display:flex;align-items:center;gap:12px}
#seek{flex:1;accent-color:#c4cbe3}#elapsed,#remaining{font-size:13px;font-variant-numeric:tabular-nums;color:#b8becf;min-width:46px}
</style></head><body>
<div id="bg"></div><div id="shade"></div>
<div id="pair"><div class="pair-card"><div class="eyebrow">OPEN MEDIA PLAYER · TV</div><h1>Kết nối TV Receiver</h1><p>Nhập mã 6 số hiển thị trong Open Media Player trên máy tính.</p>
<input id="pin" type="tel" maxlength="6" autocomplete="off" placeholder="000000"><button id="join">Kết nối</button><div id="err"></div><div id="hint">Chỉ dùng trong mạng nội bộ tin cậy.</div></div></div>
<div id="main">
  <div id="art"><div id="artwork"><div id="note"><svg viewBox="0 0 24 24" width="64" height="64" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/></svg></div><img id="cover" alt=""></div><div id="title">Open Media Player</div><div id="artist"></div><div id="msg"></div></div>
  <div id="lyricsWrap"><div id="lyrics"></div></div>
  <canvas id="spec" width="960" height="90"></canvas>
  <div id="bar">
    <button id="prev" aria-label="Trước"><svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="19 20 9 12 19 4 19 20" fill="currentColor"/><line x1="5" y1="19" x2="5" y2="5"/></svg></button><button id="play" aria-label="Phát"><span id="playGlyph"><svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><polygon points="6 4 20 12 6 20 6 4"/></svg></span></button><button id="next" aria-label="Sau"><svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polygon points="5 4 15 12 5 20 5 4" fill="currentColor"/><line x1="19" y1="5" x2="19" y2="19"/></svg></button>
    <span id="elapsed">0:00</span><input id="seek" type="range" min="0" max="1" step="0.5" value="0"><span id="remaining">-0:00</span>
    <button id="listen"><svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" style="vertical-align:middle;margin-right:6px"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/></svg>Nghe trên TV</button>
  </div>
</div>
<audio id="audio" preload="none"></audio>
<script>
(function(){
var $=function(id){return document.getElementById(id)},token='',epoch=0,visible=false,busy=false,commandBusy=false,snapshot=null,anchor=0,clock=0,seekEditing=false,holdSeekUntil=0,listen=false,audioKey='',coverKey='',lyricKey='',rows=[],active=-1,targets=new Float32Array(64),levels=new Float32Array(64),frameAt=0,lastProgressAt=0;
var audio=$('audio'),canvas=$('spec'),ctx=canvas.getContext('2d'),grad=ctx.createLinearGradient(0,0,canvas.width,0);
grad.addColorStop(0,'#744ddd');grad.addColorStop(.35,'#2eb4f4');grad.addColorStop(.7,'#4dd8ab');grad.addColorStop(1,'#e64095');
function req(path,method,cb){var x=new XMLHttpRequest();x.open(method,path,true);if(token)x.setRequestHeader('X-OMP-Token',token);x.onreadystatechange=function(){if(x.readyState===4)cb(x.status,x.responseText)};x.onerror=function(){cb(0,'')};x.send()}
function resetPair(){token='';visible=false;snapshot=null;audio.pause();try{localStorage.removeItem('omp-tv-token-v2')}catch(e){}$('main').style.display='none';$('pair').style.display='flex';$('err').textContent='Phiên hết hạn · nhập lại mã PIN'}
function pair(){var pin=($('pin').value||'').replace(/\D/g,'');if(pin.length!==6){$('err').textContent='Nhập đủ 6 chữ số';return}$('join').disabled=true;$('err').textContent='';req('/pair/'+pin,'POST',function(st,val){$('join').disabled=false;if(st===200&&val){token=val;epoch++;visible=true;try{localStorage.setItem('omp-tv-token-v2',token)}catch(e){}$('pair').style.display='none';$('main').style.display='block';poll()}else{$('err').textContent=st===429?'Quá nhiều lần thử, chờ 1 phút':'Mã PIN không đúng'}})}
$('join').onclick=pair;$('pin').onkeydown=function(e){if(e.keyCode===13)pair()};
function fmt(t){t=Math.max(0,Math.floor(t||0));return Math.floor(t/60)+':'+('0'+t%60).slice(-2)}
function command(name,value){if(commandBusy||!snapshot||!snapshot.music)return;commandBusy=true;var s=epoch;req('/control/'+name+(typeof value==='number'?'/'+value.toFixed(3):''),'POST',function(st){if(s!==epoch)return;commandBusy=false;if(st===401){resetPair();return}if(st!==200)$('msg').textContent='Không thực hiện được';poll()})}
$('play').onclick=function(){if(snapshot)command(snapshot.playing?'pause':'play')};$('prev').onclick=function(){command('previous')};$('next').onclick=function(){command('next')};
$('seek').oninput=function(){seekEditing=true;$('elapsed').textContent=fmt(+this.value);$('remaining').textContent='-'+fmt((snapshot?snapshot.duration:0)-this.value)};
$('seek').onchange=function(){seekEditing=false;holdSeekUntil=performance.now()+950;command('seek',+this.value)};
$('listen').onclick=function(){listen=!listen;this.innerHTML=listen?'<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" style="vertical-align:middle;margin-right:6px"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="23" y1="9" x2="17" y2="15"/><line x1="17" y1="9" x2="23" y2="15"/></svg>Tắt âm TV':'<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" style="vertical-align:middle;margin-right:6px"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/></svg>Nghe trên TV';if(!listen){audio.pause();audioKey=''}else if(snapshot)syncAudio(snapshot,clock)};
function syncAudio(s,elapsed){if(!listen||!s.music||!s.audio){if(!audio.paused)audio.pause();return}if(audioKey!==s.audio){audioKey=s.audio;audio.src='/audio/'+token+'/'+s.audio}if(s.playing&&audio.paused){audio.currentTime=elapsed;audio.play().catch(function(){})}else if(!s.playing&&!audio.paused){audio.pause()}else if(Math.abs(audio.currentTime-elapsed)>1.2){audio.currentTime=elapsed}}
function updateCover(key){if(key===coverKey)return;coverKey=key;if(!key){$('cover').className='';$('cover').src='';$('bg').style.backgroundImage='';$('note').style.display='flex';return}var s=epoch;req('/cover','GET',function(st,val){if(s!==epoch||st!==200||!val)return;var src='data:image/jpeg;base64,'+val;$('cover').src=src;$('cover').className='ready';$('bg').style.backgroundImage='url('+src+')';$('note').style.display='none'})}
function buildLyrics(s){var k=s.track+'|'+(s.lyrics?s.lyrics.length:0)+'|'+(s.plain?s.plain.length:0);if(k===lyricKey)return;lyricKey=k;rows=s.lyrics||[];active=-1;var box=$('lyrics');box.innerHTML='';if(rows.length){for(var i=0;i<rows.length;i++){var d=document.createElement('div');d.className='line';d.textContent=rows[i].text;box.appendChild(d)}}else if(s.plain){var p=document.createElement('div');p.id='plain';p.textContent=s.plain;box.appendChild(p)}}
function setActiveLine(idx){if(idx===active)return;var children=$('lyrics').children;if(active>=0&&active<children.length)children[active].className='line';active=idx;if(active>=0&&active<children.length){var el=children[active];el.className='line active';var offset=Math.max(0,el.offsetTop-$('lyricsWrap').clientHeight*0.36);$('lyrics').style.transform='translateY('+(-offset)+'px)'}}
function findLine(t){var lo=0,hi=rows.length-1,ans=-1;while(lo<=hi){var mid=(lo+hi)>>1;if(rows[mid].t<=t){ans=mid;lo=mid+1}else hi=mid-1}return ans}
function poll(){if(busy||!token)return;busy=true;var sent=performance.now(),s=epoch;req('/state','GET',function(st,val){busy=false;if(s!==epoch)return;if(st===401){resetPair();return}if(st!==200){snapshot=null;$('msg').textContent='Mất kết nối · đang thử lại';return}
try{var d=JSON.parse(val),now=performance.now(),prev=snapshot,changed=!prev||prev.track!==d.track;var el=Math.max(0,d.elapsed+(d.playing?Math.min(.12,(now-sent)/2000)*(d.speed||1):0));snapshot=d;anchor=now;clock=(changed||!d.playing||Math.abs(clock-el)>.65)?el:clock+(el-clock)*.22;
buildLyrics(d);for(var i=0;i<64;i++)targets[i]=(d.playing&&d.bands&&i<d.bands.length)?d.bands[i]:0;syncAudio(d,el);updateCover(d.cover);
$('playGlyph').innerHTML=d.playing?'<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/></svg>':'<svg viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true"><polygon points="6 4 20 12 6 20 6 4"/></svg>';$('seek').disabled=!d.canSeek;if(!seekEditing)$('seek').max=Math.max(1,d.duration||0);
$('title').textContent=d.music?d.title:'Open Media Player';$('artist').textContent=d.music?d.artist:'';$('msg').textContent=d.music?(d.playing?'':'Tạm dừng'):'Đang chờ nhạc'}catch(e){}})}
function frame(now){requestAnimationFrame(frame);var dt=frameAt?Math.min(.08,Math.max(0,(now-frameAt)/1000)):0;frameAt=now;if(!visible)return;
if(snapshot){if(snapshot.playing&&now-anchor<1200)clock+=dt*(snapshot.speed||1);var t=listen&&audioKey===snapshot.audio&&audio.readyState>=2&&!audio.paused?audio.currentTime:clock;if(rows.length)setActiveLine(findLine(t+(snapshot.offset||0)));if(!seekEditing&&now>holdSeekUntil&&now-lastProgressAt>80){lastProgressAt=now;$('seek').value=Math.min(snapshot.duration||0,Math.max(0,t));$('elapsed').textContent=fmt(t);$('remaining').textContent='-'+fmt((snapshot.duration||0)-t)}}
var max=0;for(var i=0;i<64;i++){var tau=targets[i]>levels[i]?.085:.18;levels[i]+=(targets[i]-levels[i])*(1-Math.exp(-dt/tau));if(levels[i]<.0005)levels[i]=0;if(levels[i]>max)max=levels[i]}
ctx.clearRect(0,0,canvas.width,canvas.height);if(max>=.002){var w=canvas.width,h=canvas.height,dx=w/63;ctx.beginPath();for(var k=0;k<64;k++){var y=h-6-levels[k]*(h-14)*(.45+.55*Math.sin(Math.PI*k/63));if(k===0)ctx.moveTo(0,y);else ctx.lineTo(k*dx,y)}ctx.strokeStyle=grad;ctx.lineWidth=2.4;ctx.stroke()}}
try{var saved=localStorage.getItem('omp-tv-token-v2');if(saved){token=saved;epoch++;visible=true;$('pair').style.display='none';$('main').style.display='block';poll()}}catch(e){}
setInterval(poll,150);requestAnimationFrame(frame);
})();
</script></body></html>
""";
}

sealed partial class MainWindow
{
    private LanTvReceiverServer? tvReceiver;
    private Window? tvDisplayWindow;
    private string? tvDisplayDeviceName;
    private VideoView? tvVideoView;
    private bool videoHostOnTv;
    private Grid? tvMusicPane;
    private Grid? tvPhotoPane;
    private WImage? tvBackdropImage;
    private WImage? tvCoverImage;
    private TextBlock? tvTitleText;
    private TextBlock? tvArtistText;
    private TextBlock? tvLyricText;
    private TextBlock? tvStatusText;
    private Border? tvProgressFill;
    private SpectrumView? tvSpectrumView;
    private WImage? tvPhotoPrimary;
    private WImage? tvPhotoCompanion;
    private Border? tvPhotoPrimaryClip;
    private Border? tvPhotoCompanionClip;
    private ScaleTransform? tvPhotoScale;
    private RotateTransform? tvPhotoRotate;
    private TranslateTransform? tvPhotoPan;
    private bool displaySettingsHooked;

    internal bool TvOutputActive => tvDisplayWindow != null || tvReceiver?.IsRunning == true || castName.Length > 0;

    private void EnsureTvReceiverInitialized()
    {
        tvReceiver ??= new LanTvReceiverServer(CaptureTvReceiverSnapshot, CaptureTvCoverBase64, ExecuteTvReceiverControl);
    }

    internal void RestoreLanTvIfEnabled()
    {
        if (Environment.GetEnvironmentVariable("CI") == "true" || !prefs.TvReceiverEnabled) return;
        StartLanTvReceiver(saveEnabled: false);
    }

    internal bool StartLanTvReceiver(bool saveEnabled = true)
    {
        EnsureTvReceiverInitialized();
        bool ok = tvReceiver!.Start(prefs.TvReceiverPin, prefs.TvReceiverToken, out var pin, out var token);
        if (ok)
        {
            prefs.TvReceiverPin = pin;
            prefs.TvReceiverToken = token;
            if (saveEnabled) prefs.TvReceiverEnabled = true;
            prefs.Save();
            status.Text = L("TV Receiver active: ", "TV Receiver đang mở: ") + tvReceiver.Address;
        }
        else
        {
            status.Text = tvReceiver.Status;
        }
        UpdateTransportGlyphs();
        return ok;
    }

    internal void DisconnectLanTvReceiver()
    {
        tvReceiver?.Stop();
        prefs.TvReceiverEnabled = false;
        prefs.TvReceiverToken = "";
        prefs.Save();
        status.Text = L("TV Receiver disconnected", "Đã ngắt kết nối TV Receiver");
        UpdateTransportGlyphs();
    }

    internal void RenewLanTvCode()
    {
        prefs.TvReceiverPin = "";
        prefs.TvReceiverToken = "";
        prefs.Save();
        StartLanTvReceiver(saveEnabled: true);
    }

    internal void ShutdownTvOutput()
    {
        CloseTvDisplay();
        tvReceiver?.Dispose();
        tvReceiver = null;
        if (displaySettingsHooked)
        {
            SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
            displaySettingsHooked = false;
        }
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e)
    {
        Dispatcher.BeginInvoke(new Action(() =>
        {
            if (closing) return;
            if (tvDisplayWindow != null && tvDisplayDeviceName != null)
            {
                var found = MonitorGeometry.AllDisplays().FirstOrDefault(d => d.DeviceName == tvDisplayDeviceName);
                if (found == null)
                {
                    CloseTvDisplay();
                    status.Text = L("External TV display disconnected", "Đã ngắt màn hình TV mở rộng");
                }
                else
                {
                    tvDisplayWindow.Left = found.BoundsDip.Left;
                    tvDisplayWindow.Top = found.BoundsDip.Top;
                    tvDisplayWindow.Width = found.BoundsDip.Width;
                    tvDisplayWindow.Height = found.BoundsDip.Height;
                }
            }
        }));
    }

    private TvReceiverStateSnapshot CaptureTvReceiverSnapshot()
    {
        if (!Dispatcher.CheckAccess())
            return Dispatcher.Invoke(CaptureTvReceiverSnapshot);

        bool isMusic = current?.Kind == "Music";
        double elapsed = isMusic ? Math.Max(0, player.Time / 1000.0) : 0;
        double duration = isMusic ? Math.Max(0, player.Length / 1000.0) : 0;
        string repeat = prefs.RepeatMode switch { RepeatMode.One => "one", RepeatMode.All => "all", _ => "off" };
        string path = isMusic && current != null && current.Uri.IsFile ? current.Uri.LocalPath : "";
        string mime = path.Length > 0 ? (LanTvReceiverServer.AudioMimeForPath(path) ?? "") : "";
        float[] rawBands = spectrumReader.Bands;
        double[] bands = new double[64];
        if (isMusic && player.IsPlaying)
            for (int i = 0; i < Math.Min(64, rawBands.Length); i++) bands[i] = Math.Clamp(rawBands[i], 0, 1);

        string coverId = isMusic && cover.Source is BitmapSource bmp
            ? $"{current?.Location}:{bmp.PixelWidth}x{bmp.PixelHeight}"
            : "";

        return new TvReceiverStateSnapshot(
            TrackId: current?.Location ?? "",
            IsMusic: isMusic,
            Title: current != null ? SongTitle(current) : "",
            Artist: current != null ? SongArtist(current) : "",
            Elapsed: elapsed,
            Duration: duration,
            Playing: isMusic && player.IsPlaying,
            Speed: isMusic ? Math.Max(0.25, player.Rate) : 1.0,
            Offset: lyricOffset + prefs.TvLyricOffset,
            Lyrics: isMusic ? lyrics.ToArray() : Array.Empty<Lyric>(),
            PlainLyrics: isMusic ? plainLyrics : "",
            CoverId: coverId,
            Bands: bands,
            AudioFilePath: path,
            AudioMime: mime,
            Volume: Math.Clamp(volume.Value / 100.0, 0, 1),
            Shuffle: shuffle,
            Repeat: repeat,
            CanSeek: isMusic && player.IsSeekable && duration > 0);
    }

    private string? CaptureTvCoverBase64()
    {
        if (!Dispatcher.CheckAccess())
            return Dispatcher.Invoke(CaptureTvCoverBase64);
        if (current?.Kind != "Music" || cover.Source is not BitmapSource bmp) return null;
        try
        {
            double scale = Math.Min(320.0 / Math.Max(1, bmp.PixelWidth), 320.0 / Math.Max(1, bmp.PixelHeight));
            BitmapSource target = scale < 1
                ? new TransformedBitmap(bmp, new ScaleTransform(scale, scale))
                : bmp;
            var enc = new JpegBitmapEncoder { QualityLevel = 78 };
            enc.Frames.Add(BitmapFrame.Create(target));
            using var ms = new MemoryStream();
            enc.Save(ms);
            return Convert.ToBase64String(ms.ToArray());
        }
        catch { return null; }
    }

    private bool ExecuteTvReceiverControl(string cmd, double? value)
    {
        return Dispatcher.Invoke(() =>
        {
            if (closing || current?.Kind != "Music") return false;
            switch (cmd)
            {
                case "play": if (!player.IsPlaying) Toggle(); return true;
                case "pause": if (player.IsPlaying) Toggle(); return true;
                case "next": Next(); return true;
                case "previous": Previous(); return true;
                case "shuffle": shuffle = !shuffle; prefs.Shuffle = shuffle; prefs.Save(); RefreshShuffleButtons(); return true;
                case "repeat":
                    prefs.RepeatMode = prefs.RepeatMode switch { RepeatMode.Off => RepeatMode.All, RepeatMode.All => RepeatMode.One, _ => RepeatMode.Off };
                    prefs.Save(); RefreshRepeatButtons(); return true;
                case "seek":
                    if (!value.HasValue || player.Length <= 0 || !player.IsSeekable) return false;
                    player.Time = (long)Math.Clamp(value.Value * 1000.0, 0, player.Length);
                    return true;
                case "volume":
                    if (!value.HasValue) return false;
                    volume.Value = Math.Clamp(value.Value * 100.0, 0, 100);
                    ApplyVolume();
                    return true;
                default: return false;
            }
        });
    }

    internal void OpenTvDisplay(MonitorDisplayInfo monitor)
    {
        CloseTvDisplay();
        if (pipWindow != null) ClosePiP();
        if (!displaySettingsHooked)
        {
            SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
            displaySettingsHooked = true;
        }
        tvDisplayDeviceName = monitor.DeviceName;
        var win = new Window
        {
            Title = "Open Media Player TV",
            Tag = "TVDisplay",
            WindowStyle = WindowStyle.None,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false,
            ShowActivated = false,
            Topmost = true,
            Background = Brushes.Black,
            Foreground = Brushes.White,
            WindowStartupLocation = WindowStartupLocation.Manual,
            Left = monitor.BoundsDip.Left,
            Top = monitor.BoundsDip.Top,
            Width = monitor.BoundsDip.Width,
            Height = monitor.BoundsDip.Height
        };

        var root = new Grid { Background = Brushes.Black };
        tvBackdropImage = new WImage { Stretch = Stretch.UniformToFill, Opacity = 0.24, Effect = new BlurEffect { Radius = 48 } };
        root.Children.Add(tvBackdropImage);

        // Music presentation pane
        tvMusicPane = new Grid { Margin = new Thickness(48, 36, 48, 28), Visibility = Visibility.Collapsed };
        tvMusicPane.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.42, GridUnitType.Star) });
        tvMusicPane.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(0.58, GridUnitType.Star) });
        tvMusicPane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        tvMusicPane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(90) });
        tvMusicPane.RowDefinitions.Add(new RowDefinition { Height = new GridLength(12) });

        var leftCol = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        tvCoverImage = new WImage { Width = 340, Height = 340, Stretch = Stretch.Uniform };
        var coverBorder = new Border { CornerRadius = new CornerRadius(14), ClipToBounds = true, Background = new SolidColorBrush(Color.FromRgb(32, 34, 44)), Child = tvCoverImage };
        tvTitleText = new TextBlock { FontSize = 30, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 18, 0, 6) };
        tvArtistText = new TextBlock { FontSize = 18, Foreground = new SolidColorBrush(Color.FromRgb(190, 194, 210)), TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap };
        leftCol.Children.Add(coverBorder); leftCol.Children.Add(tvTitleText); leftCol.Children.Add(tvArtistText);
        tvMusicPane.Children.Add(leftCol);

        tvLyricText = new TextBlock { FontSize = 28, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(32, 0, 12, 0), LineHeight = 42 };
        Grid.SetColumn(tvLyricText, 1);
        tvMusicPane.Children.Add(tvLyricText);

        tvSpectrumView = new SpectrumView { Height = 82, Ink = Brushes.White };
        Grid.SetRow(tvSpectrumView, 1); Grid.SetColumnSpan(tvSpectrumView, 2);
        tvMusicPane.Children.Add(tvSpectrumView);

        var barTrack = new Border { Height = 5, CornerRadius = new CornerRadius(3), Background = new SolidColorBrush(Color.FromArgb(64, 255, 255, 255)), HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Center };
        tvProgressFill = new Border { Height = 5, CornerRadius = new CornerRadius(3), Background = Brushes.White, HorizontalAlignment = HorizontalAlignment.Left, Width = 0 };
        barTrack.Child = tvProgressFill;
        Grid.SetRow(barTrack, 2); Grid.SetColumnSpan(barTrack, 2);
        tvMusicPane.Children.Add(barTrack);
        root.Children.Add(tvMusicPane);

        // Photo / slideshow presentation pane
        tvPhotoPane = new Grid { Background = Brushes.Black, Visibility = Visibility.Collapsed, ClipToBounds = true };
        tvPhotoScale = new ScaleTransform(1, 1);
        tvPhotoRotate = new RotateTransform(0);
        tvPhotoPan = new TranslateTransform(0, 0);
        var tg = new TransformGroup(); tg.Children.Add(tvPhotoScale); tg.Children.Add(tvPhotoRotate); tg.Children.Add(tvPhotoPan);
        var photoHost = new Grid { RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = tg };
        photoHost.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        photoHost.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        tvPhotoPrimary = new WImage { Stretch = Stretch.Uniform };
        tvPhotoCompanion = new WImage { Stretch = Stretch.Uniform };
        tvPhotoPrimaryClip = new Border { ClipToBounds = true, Child = tvPhotoPrimary, Margin = new Thickness(8) };
        tvPhotoCompanionClip = new Border { ClipToBounds = true, Child = tvPhotoCompanion, Margin = new Thickness(8), Visibility = Visibility.Collapsed };
        Grid.SetColumn(tvPhotoCompanionClip, 1);
        photoHost.Children.Add(tvPhotoPrimaryClip);
        photoHost.Children.Add(tvPhotoCompanionClip);
        tvPhotoPane.Children.Add(photoHost);
        root.Children.Add(tvPhotoPane);

        // Video presentation surface
        tvVideoView = new VideoView { Visibility = Visibility.Collapsed };
        root.Children.Add(tvVideoView);

        tvStatusText = new TextBlock { Text = "Open Media Player", FontSize = 36, FontWeight = FontWeights.SemiBold, Foreground = Brushes.White, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Visibility = Visibility.Collapsed };
        root.Children.Add(tvStatusText);

        win.Content = root;
        win.PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; CloseTvDisplay(); } };
        win.Closed += (_, _) => CleanupTvDisplayReferences();
        tvDisplayWindow = win;
        win.Show();
        SyncTvDisplay();
        UpdateTransportGlyphs();
    }

    internal void CloseTvDisplay()
    {
        var old = tvDisplayWindow;
        tvDisplayWindow = null;
        tvDisplayDeviceName = null;
        if (videoHostOnTv)
        {
            videoHostOnTv = false;
            if (tvVideoView != null) tvVideoView.MediaPlayer = null;
            if (!closing && currentMode == "video" && pipWindow == null)
            {
                video.MediaPlayer = player;
                Dispatcher.BeginInvoke(new Action(ApplyVideoSizing));
            }
        }
        if (old != null) { try { old.Close(); } catch { } }
        CleanupTvDisplayReferences();
        UpdateTransportGlyphs();
    }

    private void CleanupTvDisplayReferences()
    {
        tvDisplayWindow = null;
        tvDisplayDeviceName = null;
        tvVideoView = null;
        tvMusicPane = null;
        tvPhotoPane = null;
        tvBackdropImage = null;
        tvCoverImage = null;
        tvTitleText = null;
        tvArtistText = null;
        tvLyricText = null;
        tvStatusText = null;
        tvProgressFill = null;
        tvSpectrumView = null;
        tvPhotoPrimary = null;
        tvPhotoCompanion = null;
        tvPhotoPrimaryClip = null;
        tvPhotoCompanionClip = null;
    }

    internal void SyncTvDisplay()
    {
        if (tvDisplayWindow == null || closing) return;
        if (current == null)
        {
            if (tvMusicPane != null) tvMusicPane.Visibility = Visibility.Collapsed;
            if (tvPhotoPane != null) tvPhotoPane.Visibility = Visibility.Collapsed;
            if (tvVideoView != null) tvVideoView.Visibility = Visibility.Collapsed;
            if (tvStatusText != null) tvStatusText.Visibility = Visibility.Visible;
            return;
        }
        if (tvStatusText != null) tvStatusText.Visibility = Visibility.Collapsed;
        if (current.Kind == "Music")
        {
            if (videoHostOnTv && tvVideoView != null) { tvVideoView.MediaPlayer = null; videoHostOnTv = false; video.MediaPlayer = player; }
            if (tvVideoView != null) tvVideoView.Visibility = Visibility.Collapsed;
            if (tvPhotoPane != null) tvPhotoPane.Visibility = Visibility.Collapsed;
            if (tvMusicPane != null) tvMusicPane.Visibility = Visibility.Visible;
            if (tvBackdropImage != null) tvBackdropImage.Source = cover.Source;
            if (tvCoverImage != null) tvCoverImage.Source = cover.Source;
            if (tvTitleText != null) tvTitleText.Text = SongTitle(current);
            if (tvArtistText != null) tvArtistText.Text = SongArtist(current);
            if (tvLyricText != null)
            {
                if (lyrics.Count > 0)
                {
                    double t = Math.Max(0, player.Time / 1000.0) + lyricOffset + prefs.TvLyricOffset;
                    int idx = -1;
                    for (int i = 0; i < lyrics.Count; i++) { if (lyrics[i].Seconds <= t) idx = i; else break; }
                    var lines = new List<string>();
                    if (idx > 0) lines.Add(lyrics[idx - 1].Text);
                    if (idx >= 0) lines.Add(lyrics[idx].Text);
                    if (idx + 1 < lyrics.Count) lines.Add(lyrics[idx + 1].Text);
                    tvLyricText.Text = lines.Count > 0 ? string.Join("\n\n", lines) : lyrics[0].Text;
                }
                else tvLyricText.Text = plainLyrics.Length > 400 ? plainLyrics[..400] : plainLyrics;
            }
            if (tvSpectrumView != null)
            {
                tvSpectrumView.StyleIndex = prefs.SpectrumStyle;
                tvSpectrumView.Frame(spectrumReader.Bands, TimeSpan.FromMilliseconds(Environment.TickCount64), EffectsEnabled);
            }
            if (tvProgressFill != null && tvProgressFill.Parent is FrameworkElement track && player.Length > 0)
                tvProgressFill.Width = Math.Max(0, track.ActualWidth * Math.Clamp((double)player.Time / player.Length, 0, 1));
        }
        else if (current.Kind == "Photos")
        {
            if (videoHostOnTv && tvVideoView != null) { tvVideoView.MediaPlayer = null; videoHostOnTv = false; video.MediaPlayer = player; }
            if (tvVideoView != null) tvVideoView.Visibility = Visibility.Collapsed;
            if (tvMusicPane != null) tvMusicPane.Visibility = Visibility.Collapsed;
            if (tvBackdropImage != null) tvBackdropImage.Source = null;
            if (tvPhotoPane != null)
            {
                tvPhotoPane.Visibility = Visibility.Visible;
                tvPhotoPane.Background = slideshowNavigator.Running
                    ? new SolidColorBrush(ParseSlideColor(prefs.SlideshowBackground))
                    : Brushes.Black;
            }
            var corner = new CornerRadius(slideshowNavigator.Running ? Math.Clamp(prefs.SlideshowCornerRadius, 0, 32) : 0);
            if (tvPhotoPrimaryClip != null) tvPhotoPrimaryClip.CornerRadius = corner;
            if (tvPhotoCompanionClip != null) tvPhotoCompanionClip.CornerRadius = corner;
            if (tvPhotoPrimary != null) tvPhotoPrimary.Source = currentSlidePrimaryBitmap ?? (image.Source as BitmapSource);
            if (tvPhotoCompanion != null && tvPhotoCompanionClip != null)
            {
                if (slideshowNavigator.Running && currentSlideCompanionBitmap != null)
                {
                    tvPhotoCompanion.Source = currentSlideCompanionBitmap;
                    tvPhotoCompanionClip.Visibility = Visibility.Visible;
                }
                else
                {
                    tvPhotoCompanion.Source = null;
                    tvPhotoCompanionClip.Visibility = Visibility.Collapsed;
                }
            }
            if (tvPhotoScale != null && tvPhotoRotate != null && tvPhotoPan != null)
            {
                tvPhotoScale.ScaleX = photoScale.ScaleX;
                tvPhotoScale.ScaleY = photoScale.ScaleY;
                tvPhotoRotate.Angle = photoRotation.Angle;
                tvPhotoPan.X = photoPan.X;
                tvPhotoPan.Y = photoPan.Y;
            }
        }
        else if (currentMode == "video" && castName.Length == 0)
        {
            if (tvMusicPane != null) tvMusicPane.Visibility = Visibility.Collapsed;
            if (tvPhotoPane != null) tvPhotoPane.Visibility = Visibility.Collapsed;
            if (tvBackdropImage != null) tvBackdropImage.Source = null;
            if (tvVideoView != null)
            {
                tvVideoView.Visibility = Visibility.Visible;
                if (!videoHostOnTv)
                {
                    video.MediaPlayer = null;
                    tvVideoView.MediaPlayer = player;
                    videoHostOnTv = true;
                }
            }
        }
    }

    internal void ShowTvAndCastOutputDialog()
    {
        StartCastDiscovery();
        EnsureTvReceiverInitialized();
        var win = new Window
        {
            Title = L("Cast & TV Output", "Phát ra TV & Cast"),
            Owner = this,
            Width = 480,
            Height = 560,
            MinWidth = 380,
            MinHeight = 400,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ShowInTaskbar = false
        };
        var root = new DockPanel { Margin = new Thickness(16) };
        win.Content = root;

        var header = new StackPanel { Margin = new Thickness(0, 0, 0, 10) };
        DockPanel.SetDock(header, Dock.Top);
        header.Children.Add(new TextBlock { Text = L("Cast & TV Output", "Phát ra TV & Cast"), FontSize = 18, FontWeight = FontWeights.SemiBold, Foreground = ink });
        if (current != null)
            header.Children.Add(new TextBlock { Text = SongTitle(current), Foreground = mutedInk, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 3, 0, 0) });
        root.Children.Add(header);

        var body = new StackPanel();
        var scroll = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        root.Children.Add(scroll);

        Border Card(string title, UIElement content)
        {
            var stack = new StackPanel();
            stack.Children.Add(new TextBlock { Text = title, FontWeight = FontWeights.SemiBold, FontSize = 13, Foreground = accent, Margin = new Thickness(0, 0, 0, 8) });
            stack.Children.Add(content);
            return new Border { Background = panel, BorderBrush = outline, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10), Padding = new Thickness(12), Margin = new Thickness(0, 0, 0, 10), Child = stack };
        }

        // Section 1: External Display TV Presentation
        var displayPanel = new StackPanel();
        void FillDisplays()
        {
            displayPanel.Children.Clear();
            if (tvDisplayWindow != null)
            {
                displayPanel.Children.Add(B(L("Close TV display", "Đóng màn hình TV"), () => { CloseTvDisplay(); FillDisplays(); }));
            }
            else
            {
                var currentDev = MonitorGeometry.CurrentDeviceName(this);
                var externals = MonitorGeometry.AllDisplays().Where(d => d.DeviceName != currentDev).ToList();
                if (externals.Count == 0)
                {
                    displayPanel.Children.Add(new TextBlock { Text = L("No secondary display detected. Connect an HDMI/Miracast display to present fullscreen on TV.", "Chưa phát hiện màn hình phụ. Kết nối màn hình HDMI/Miracast để trình chiếu toàn màn hình trên TV."), TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, FontSize = 12 });
                }
                else
                {
                    foreach (var mon in externals)
                    {
                        var target = mon;
                        displayPanel.Children.Add(B(L("Play on ", "Phát trên ") + target.FriendlyName, () => { OpenTvDisplay(target); win.Close(); }));
                    }
                }
            }
        }
        FillDisplays();
        body.Children.Add(Card(L("Player on TV (External Display)", "Trình phát trên TV (Màn hình mở rộng)"), displayPanel));

        // Section 2: TV Receiver over LAN
        var lanPanel = new StackPanel();
        var offsetText = new TextBlock { Text = string.Format(CultureInfo.InvariantCulture, "{0:+0.00;-0.00;+0.00}s", prefs.TvLyricOffset), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 6, 0), Foreground = ink };
        void FillLan()
        {
            lanPanel.Children.Clear();
            if (tvReceiver?.IsRunning == true)
            {
                var addrBox = new TextBox { Text = tvReceiver.Address, IsReadOnly = true, Margin = new Thickness(0, 0, 0, 6) };
                lanPanel.Children.Add(addrBox);
                lanPanel.Children.Add(new TextBlock { Text = tvReceiver.Code, FontSize = 26, FontWeight = FontWeights.Bold, FontFamily = new FontFamily("Consolas"), Foreground = accent, Margin = new Thickness(0, 2, 0, 6) });
                lanPanel.Children.Add(new TextBlock { Text = L("Open this address in the TV browser and enter the 6-digit PIN. Use on a trusted LAN Wi-Fi network only.", "Mở địa chỉ này trên trình duyệt TV và nhập mã PIN 6 số. Chỉ dùng trên mạng Wi-Fi nội bộ tin cậy."), TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, FontSize = 11.5, Margin = new Thickness(0, 0, 0, 8) });
                var row = new WrapPanel();
                row.Children.Add(B(L("Copy address", "Sao chép địa chỉ"), () => { try { Clipboard.SetText(tvReceiver.Address); status.Text = L("Address copied", "Đã sao chép địa chỉ"); } catch { } }));
                row.Children.Add(B(L("New code", "Đổi mã"), () => { RenewLanTvCode(); FillLan(); }));
                row.Children.Add(B(L("Disconnect", "Ngắt kết nối"), () => { DisconnectLanTvReceiver(); FillLan(); }));
                lanPanel.Children.Add(row);
            }
            else
            {
                lanPanel.Children.Add(B(L("Start TV Receiver over LAN", "Bật TV Receiver qua LAN"), () => { StartLanTvReceiver(); FillLan(); }));
                if (!string.IsNullOrEmpty(tvReceiver?.Status))
                    lanPanel.Children.Add(new TextBlock { Text = tvReceiver.Status, Foreground = mutedInk, TextWrapping = TextWrapping.Wrap, FontSize = 11.5, Margin = new Thickness(0, 6, 0, 0) });
            }
            var offsetRow = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 8, 0, 0) };
            offsetRow.Children.Add(new TextBlock { Text = L("TV lyric offset", "Độ trễ lời trên TV"), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0), Foreground = ink });
            void SetOffset(double v) { prefs.TvLyricOffset = Math.Clamp(Math.Round(v, 2), -10, 10); prefs.Save(); offsetText.Text = string.Format(CultureInfo.InvariantCulture, "{0:+0.00;-0.00;+0.00}s", prefs.TvLyricOffset); SyncTvDisplay(); }
            offsetRow.Children.Add(B("−", () => SetOffset(prefs.TvLyricOffset - 0.25)));
            offsetRow.Children.Add(offsetText);
            offsetRow.Children.Add(B("+", () => SetOffset(prefs.TvLyricOffset + 0.25)));
            offsetRow.Children.Add(B("0", () => SetOffset(0)));
            lanPanel.Children.Add(offsetRow);
        }
        FillLan();
        body.Children.Add(Card(L("TV Receiver over LAN", "TV Receiver qua mạng LAN"), lanPanel));

        // Section 3: Google Cast (existing VLC RendererDiscoverer)
        var castPanel = new StackPanel();
        var castList = new ListBox { Background = surface, Foreground = ink, MinHeight = 84, MaxHeight = 140, BorderThickness = new Thickness(1), BorderBrush = outline, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var castInfo = new TextBlock { TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, FontSize = 12, Margin = new Thickness(0, 6, 0, 6) };
        var connectBtn = B(I18n.T("Connect"), () => { if (castList.SelectedItem is ListBoxItem { Tag: string key } && castDevices.TryGetValue(key, out var device)) ConnectCast(device); });
        var disconnectBtn = B(I18n.T("Disconnect Cast"), () => DisconnectCast(true));
        void FillCast()
        {
            var selected = (castList.SelectedItem as ListBoxItem)?.Tag as string;
            var keys = castDevices.Keys.OrderBy(x => x).ToArray();
            var stamp = string.Join("|", keys.Select(k => k + ":" + (CanCast(castDevices[k]) ? "1" : "0"))) + ":" + castDeviceKey;
            if (!Equals(castList.Tag, stamp))
            {
                castList.Tag = stamp;
                castList.Items.Clear();
                foreach (var key in keys)
                {
                    var device = castDevices[key];
                    var rowPanel = new StackPanel { Orientation = Orientation.Horizontal, SnapsToDevicePixels = true, UseLayoutRounding = true }; rowPanel.Children.Add(new System.Windows.Shapes.Path { Data = Geometry.Parse(device.CanRenderVideo ? "M3,5 L21,5 L21,17 L3,17 Z M8,21 L16,21 M12,17 L12,21" : "M9,18 L9,5 L21,3 L21,16 M6,18 A3,3 0 1,1 5.99,18 Z M18,16 A3,3 0 1,1 17.99,16 Z"), Stroke = key == castDeviceKey ? accent : ink, StrokeThickness = 1.8, Width = 16, Height = 16, Stretch = Stretch.Uniform, SnapsToDevicePixels = true, UseLayoutRounding = true, Margin = new Thickness(0, 0, 8, 0), VerticalAlignment = VerticalAlignment.Center }); rowPanel.Children.Add(new TextBlock { Text = device.Name, Foreground = key == castDeviceKey ? accent : ink, VerticalAlignment = VerticalAlignment.Center }); if (key == castDeviceKey) rowPanel.Children.Add(new System.Windows.Shapes.Path { Data = Geometry.Parse("M20,6 L9,17 L4,12"), Stroke = accent, StrokeThickness = 2.2, Width = 14, Height = 14, Stretch = Stretch.Uniform, SnapsToDevicePixels = true, UseLayoutRounding = true, Margin = new Thickness(8, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center }); var row = new ListBoxItem { Tag = key, Content = rowPanel, IsEnabled = CanCast(device), Padding = new Thickness(8), Foreground = key == castDeviceKey ? accent : ink };
                    castList.Items.Add(row);
                    if (key == (selected ?? castDeviceKey) && row.IsEnabled) castList.SelectedItem = row;
                }
            }
            connectBtn.IsEnabled = castList.SelectedItem is ListBoxItem { Tag: string chosen } && chosen != castDeviceKey && castDevices.TryGetValue(chosen, out var d) && CanCast(d);
            disconnectBtn.IsEnabled = castName.Length > 0;
            castInfo.Text = castName.Length > 0 ? castName + " · " + castStatus : castStatus.Length > 0 ? castStatus : keys.Length == 0 ? I18n.T("Searching for Cast devices") : I18n.T("Choose a Cast device");
        }
        castList.SelectionChanged += (_, _) => FillCast();
        var castButtons = new WrapPanel();
        castButtons.Children.Add(connectBtn);
        castButtons.Children.Add(disconnectBtn);
        castButtons.Children.Add(B(I18n.T("Scan again"), () =>
        {
            if (castName.Length == 0)
            {
                rendererDiscovery?.Stop(); rendererDiscovery?.Dispose(); rendererDiscovery = null;
                foreach (var device in castDevices.Values) device.Dispose();
                castDevices.Clear(); castStatus = ""; StartCastDiscovery(); FillCast();
            }
        }));
        castPanel.Children.Add(castList);
        castPanel.Children.Add(castInfo);
        castPanel.Children.Add(castButtons);
        body.Children.Add(Card("Google Cast", castPanel));

        // Section 4: Windows system wireless display (Miracast) & audio output
        var sysPanel = new StackPanel();
        sysPanel.Children.Add(new TextBlock { Text = I18n.T("Windows wireless display is Miracast, not AirPlay."), TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, FontSize = 12, Margin = new Thickness(0, 0, 0, 8) });
        var sysRow = new WrapPanel();
        sysRow.Children.Add(B(I18n.T("Wireless display settings"), () => { try { Process.Start(new ProcessStartInfo("ms-settings:display") { UseShellExecute = true }); } catch { } }));
        sysRow.Children.Add(B(L("Audio output settings", "Cài đặt đầu ra âm thanh"), () => { try { Process.Start(new ProcessStartInfo("ms-settings:sound") { UseShellExecute = true }); } catch { } }));
        sysPanel.Children.Add(sysRow);
        body.Children.Add(Card(L("Windows Display & Audio", "Màn hình & Âm thanh Windows"), sysPanel));

        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        timer.Tick += (_, _) => FillCast();
        win.Closed += (_, _) => timer.Stop();
        FillCast();
        timer.Start();
        PopupTheme.Apply(win);
        win.ShowDialog();
    }
}
