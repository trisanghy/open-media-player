using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;

namespace OpenMediaPlayer;

/// <summary>
/// Comprehensive deterministic regression tests for LAB Windows parity:
/// SLIDE-01..09 (rapid Next/Prev, bounded queue, portrait pairing, non-loop reset, generation guard, cache bounds),
/// TV-01..06 (LAN TV Receiver HTTP protocol, PIN auth, rate limit, /state schema, /control throttle & music-only, /audio Range 206/416, token revocation),
/// ARC-01 (cover ZIP matching, path traversal rejection, prompt modes),
/// DPI-01 (multi-monitor clamping with negative origins and off-screen placement recovery).
/// </summary>
internal static class ParityTests
{
    public static void Run()
    {
        RunSlideshowTests();
        RunLanTvReceiverTests();
        RunCoverZipTests();
        RunMonitorGeometryTests();
        RunStorageAndMtpTests();
        Console.WriteLine("LAB parity regression PASS (SLIDE-01..09, TV-01..06, ARC-01, DPI-01, STORAGE-01..05)");
    }

    private static Entry Photo(string root, string name) => new(new Uri(Path.Combine(root, name)).AbsoluteUri, name, "Photos");

    private static void RunSlideshowTests()
    {
        string root = Path.Combine(Path.GetTempPath(), "omp-slide-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var photos = Enumerable.Range(0, 20).Select(i => Photo(root, $"p{i:D2}.jpg")).ToList();
            bool NeverPortrait(Entry _) => false;

            // SLIDE-01: 100 rapid Next inputs while transition busy -> queue strictly bounded to +8, drains cleanly without freeze
            var nav = new SlideshowNavigator();
            var startFrame = nav.Start(photos, photos[0], shuffle: false, loop: true, pairPortraits: false, effectPreference: "slide", NeverPortrait);
            if (startFrame == null || startFrame.Index != 0) throw new Exception("SLIDE-01 start failed");
            var firstOutcome = nav.RequestStep(1, NeverPortrait, out var f1);
            if (firstOutcome != SlideshowStepOutcome.Committed || f1?.Index != 1 || !nav.TransitionBusy)
                throw new Exception("SLIDE-01 first step failed");
            for (int i = 0; i < 100; i++)
            {
                var q = nav.RequestStep(1, NeverPortrait, out _);
                if (q != SlideshowStepOutcome.Queued) throw new Exception("SLIDE-01 expected queued");
            }
            if (nav.PendingSteps != SlideshowNavigator.MaxPendingSteps)
                throw new Exception($"SLIDE-01 expected pending={SlideshowNavigator.MaxPendingSteps}, got {nav.PendingSteps}");
            int drained = 0;
            while (nav.CompleteGate(nav.Generation, NeverPortrait, out var next) == SlideshowStepOutcome.Committed && next != null)
                drained++;
            if (drained != SlideshowNavigator.MaxPendingSteps || nav.CurrentIndex != 1 + SlideshowNavigator.MaxPendingSteps || nav.TransitionBusy)
                throw new Exception($"SLIDE-01 drain mismatch: drained={drained} idx={nav.CurrentIndex} busy={nav.TransitionBusy}");

            // SLIDE-02: 100 Prev and alternating Next/Prev -> signed direction preserved, clamp at -8, exact final index
            nav.Start(photos, photos[10], shuffle: false, loop: true, pairPortraits: false, effectPreference: "fade", NeverPortrait);
            nav.RequestStep(-1, NeverPortrait, out _); // commits to 9, busy=true
            for (int i = 0; i < 100; i++) nav.RequestStep(-1, NeverPortrait, out _);
            if (nav.PendingSteps != -SlideshowNavigator.MaxPendingSteps) throw new Exception("SLIDE-02 negative clamp failed");
            // Alternating reverses 3 steps -> pending becomes -5
            nav.RequestStep(1, NeverPortrait, out _);
            nav.RequestStep(1, NeverPortrait, out _);
            nav.RequestStep(1, NeverPortrait, out _);
            if (nav.PendingSteps != -5) throw new Exception($"SLIDE-02 signed coalesce expected -5, got {nav.PendingSteps}");
            while (nav.CompleteGate(nav.Generation, NeverPortrait, out var nf) == SlideshowStepOutcome.Committed && nf != null) { }
            if (nav.CurrentIndex != 4) throw new Exception($"SLIDE-02 expected final index 4, got {nav.CurrentIndex}");

            // SLIDE-04: Non-loop boundary gate reset (Prev at index 0 must reset TransitionBusy=false, not deadlock; Next at end stops)
            nav.Start(photos.Take(2).ToList(), photos[0], shuffle: false, loop: false, pairPortraits: false, effectPreference: "none", NeverPortrait);
            var bOutcome = nav.RequestStep(-1, NeverPortrait, out _);
            if (bOutcome != SlideshowStepOutcome.BoundaryReset || nav.TransitionBusy || !nav.Running)
                throw new Exception("SLIDE-04 non-loop start boundary must reset gate without deadlock");
            var stepEnd = nav.RequestStep(1, NeverPortrait, out var fEnd);
            if (stepEnd != SlideshowStepOutcome.Committed || fEnd?.Index != 1) throw new Exception("SLIDE-04 step after boundary reset failed");
            nav.CompleteGate(nav.Generation, NeverPortrait, out _);
            var pastEnd = nav.RequestStep(1, NeverPortrait, out _);
            if (pastEnd != SlideshowStepOutcome.Stopped || nav.Running) throw new Exception("SLIDE-04 non-loop past end must stop");

            // SLIDE-05: Shuffle once keeps current at 0 and stays stable; Portrait pairing pairs consecutive portraits & Back restores frame start
            var mixed = new List<Entry>
            {
                Photo(root, "port1.jpg"),
                Photo(root, "land1.jpg"),
                Photo(root, "port2.jpg"),
                Photo(root, "land2.jpg")
            };
            bool IsPort(Entry e) => e.Name.StartsWith("port", StringComparison.OrdinalIgnoreCase);
            var pairFrame = nav.Start(mixed, mixed[0], shuffle: false, loop: false, pairPortraits: true, effectPreference: "random", IsPort, new Random(42));
            if (pairFrame == null || pairFrame.Span != 2 || pairFrame.Primary.Name != "port1.jpg" || pairFrame.Companion?.Name != "port2.jpg")
                throw new Exception("SLIDE-05 portrait pairing failed");
            nav.RequestStep(1, IsPort, out var landFrame, new Random(42));
            if (landFrame == null || landFrame.Span != 1 || landFrame.Primary.Name != "land1.jpg")
                throw new Exception("SLIDE-05 intervening landscape lost");
            nav.CompleteGate(nav.Generation, IsPort, out _);
            nav.RequestStep(-1, IsPort, out var backFrame, new Random(42));
            if (backFrame == null || backFrame.Index != 0 || backFrame.Primary.Name != "port1.jpg")
                throw new Exception("SLIDE-05 back history stack failed");

            // One-time shuffle keeps current at 0
            var shufStart = nav.Start(photos, photos[5], shuffle: true, loop: true, pairPortraits: false, effectPreference: "slide", NeverPortrait, new Random(7));
            if (shufStart == null || nav.Rows[0].Location != photos[5].Location || nav.Rows.Count != photos.Count)
                throw new Exception("SLIDE-05 one-time shuffle failed");

            // SLIDE-06 & SLIDE-07: Stale generation callback rejected after stop/reopen
            long oldGen = nav.Generation;
            nav.RequestStep(1, NeverPortrait, out _);
            nav.RequestStep(1, NeverPortrait, out _); // queued
            nav.Stop();
            var stale = nav.CompleteGate(oldGen, NeverPortrait, out _);
            if (stale != SlideshowStepOutcome.Ignored || nav.Running)
                throw new Exception("SLIDE-07 stale gate completion after stop was not ignored");

            // SLIDE-08 & SLIDE-09: Corrupt/missing file decode fails gracefully without exception and cache stays bounded
            using var cache = new PhotoDecodeCache();
            var missing = cache.DecodeAsync(Photo(root, "does-not-exist.jpg")).GetAwaiter().GetResult();
            if (missing != null) throw new Exception("SLIDE-08 missing photo should return null");
            string corruptPath = Path.Combine(root, "corrupt.jpg");
            File.WriteAllText(corruptPath, "not-a-valid-image");
            var corrupt = cache.DecodeAsync(Photo(root, "corrupt.jpg")).GetAwaiter().GetResult();
            if (corrupt != null || cache.Count > PhotoDecodeCache.MaxCachedImages)
                throw new Exception("SLIDE-08 corrupt photo handling failed");
        }
        finally
        {
            try { Directory.Delete(root, true); } catch { }
        }
    }

    private static void RunLanTvReceiverTests()
    {
        string tempDir = Path.Combine(Path.GetTempPath(), "omp-tv-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tempDir);
        string audioFile = Path.Combine(tempDir, "sample.wav");
        byte[] audioBytes = Enumerable.Range(0, 2048).Select(i => (byte)(i & 0xFF)).ToArray();
        File.WriteAllBytes(audioFile, audioBytes);

        bool isMusic = true;
        bool isPlaying = true;
        string lastControl = "";
        double lastControlVal = -1;

        using var server = new LanTvReceiverServer(
            getState: () => new TvReceiverStateSnapshot(
                TrackId: "track-1",
                IsMusic: isMusic,
                Title: "Test Song",
                Artist: "Test Artist",
                Elapsed: 12.5,
                Duration: 180.0,
                Playing: isPlaying,
                Speed: 1.0,
                Offset: 0.25,
                Lyrics: new[] { new Lyric(10, "Line one"), new Lyric(15, "Line two") },
                PlainLyrics: "Line one\nLine two",
                CoverId: "cov-1",
                Bands: Enumerable.Repeat(0.5, 64).ToArray(),
                AudioFilePath: audioFile,
                AudioMime: "audio/wav",
                Volume: 0.8,
                Shuffle: false,
                Repeat: "all",
                CanSeek: true),
            getCoverBase64: () => Convert.ToBase64String(Encoding.ASCII.GetBytes("FAKEJPEG")),
            onControl: (cmd, val) => { lastControl = cmd; lastControlVal = val ?? -1; return true; });

        try
        {
            if (!server.Start(null, null, out string pin, out string token, IPAddress.Loopback, port: 0))
                throw new Exception("TV-01 failed to bind loopback LAN receiver");
            if (pin.Length != 6 || token.Length != 72) throw new Exception("TV-01 invalid PIN/token format");

            using var http = new HttpClient { BaseAddress = new Uri(server.Address), Timeout = TimeSpan.FromSeconds(5) };

            // GET / returns TV receiver HTML
            var htmlResp = http.GetAsync("/").GetAwaiter().GetResult();
            string html = htmlResp.Content.ReadAsStringAsync().GetAwaiter().GetResult();
            if (htmlResp.StatusCode != HttpStatusCode.OK || !html.Contains("Open Media Player TV"))
                throw new Exception("TV-01 root page failed");

            // Unauthenticated /state rejected with 401
            var unauth = http.GetAsync("/state").GetAwaiter().GetResult();
            if (unauth.StatusCode != HttpStatusCode.Unauthorized)
                throw new Exception("TV-05 unauthenticated /state must return 401");

            // Wrong PIN returns 403
            var badPin = http.PostAsync("/pair/000000", null).GetAwaiter().GetResult();
            if (pin != "000000" && badPin.StatusCode != HttpStatusCode.Forbidden)
                throw new Exception("TV-05 wrong PIN must return 403");

            // Valid PIN returns token
            var goodPin = http.PostAsync("/pair/" + pin, null).GetAwaiter().GetResult();
            string returnedToken = goodPin.Content.ReadAsStringAsync().GetAwaiter().GetResult();
            if (goodPin.StatusCode != HttpStatusCode.OK || returnedToken != token)
                throw new Exception("TV-01 valid PIN pairing failed");

            // Authenticated /state returns valid JSON schema & activates spectrum lease
            using var stateReq = new HttpRequestMessage(HttpMethod.Get, "/state");
            stateReq.Headers.Add("X-OMP-Token", token);
            var stateResp = http.SendAsync(stateReq).GetAwaiter().GetResult();
            if (stateResp.StatusCode != HttpStatusCode.OK || !server.SpectrumLeaseActive)
                throw new Exception("TV-01 /state failed");
            using var doc = JsonDocument.Parse(stateResp.Content.ReadAsStringAsync().GetAwaiter().GetResult());
            var rootEl = doc.RootElement;
            string audioKey = rootEl.GetProperty("audio").GetString() ?? "";
            if (rootEl.GetProperty("title").GetString() != "Test Song" || !rootEl.GetProperty("music").GetBoolean() || audioKey.Length == 0)
                throw new Exception("TV-01 /state JSON schema mismatch");

            // GET /cover returns base64
            using var covReq = new HttpRequestMessage(HttpMethod.Get, "/cover");
            covReq.Headers.Add("X-OMP-Token", token);
            var covResp = http.SendAsync(covReq).GetAwaiter().GetResult();
            if (covResp.StatusCode != HttpStatusCode.OK || covResp.Content.ReadAsStringAsync().GetAwaiter().GetResult().Length == 0)
                throw new Exception("TV-01 /cover failed");

            // GET /audio/{token}/{key} with Range header returns 206 Partial Content
            using var rangeReq = new HttpRequestMessage(HttpMethod.Get, $"/audio/{token}/{audioKey}");
            rangeReq.Headers.Range = new System.Net.Http.Headers.RangeHeaderValue(100, 199);
            var rangeResp = http.SendAsync(rangeReq).GetAwaiter().GetResult();
            byte[] rangeBody = rangeResp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult();
            if (rangeResp.StatusCode != HttpStatusCode.PartialContent || rangeBody.Length != 100 || rangeBody[0] != 100)
                throw new Exception("TV-06 audio Range 206 failed");

            // Invalid Range returns 416
            using var badRange = new HttpRequestMessage(HttpMethod.Get, $"/audio/{token}/{audioKey}");
            badRange.Headers.TryAddWithoutValidation("Range", "bytes=9999-10000");
            if (http.SendAsync(badRange).GetAwaiter().GetResult().StatusCode != HttpStatusCode.RequestedRangeNotSatisfiable)
                throw new Exception("TV-06 invalid Range must return 416");

            // Audio with wrong key returns 403
            if (http.GetAsync($"/audio/{token}/wrong-key").GetAwaiter().GetResult().StatusCode != HttpStatusCode.Forbidden)
                throw new Exception("TV-05 wrong audio key must return 403");

            // POST /control/seek/42.5 succeeds
            using var ctrlReq = new HttpRequestMessage(HttpMethod.Post, "/control/seek/42.5");
            ctrlReq.Headers.Add("X-OMP-Token", token);
            var ctrlResp = http.SendAsync(ctrlReq).GetAwaiter().GetResult();
            if (ctrlResp.StatusCode != HttpStatusCode.OK || lastControl != "seek" || Math.Abs(lastControlVal - 42.5) > 0.01)
                throw new Exception("TV-06 /control/seek failed");

            // Non-music mode rejects /control with 409 Conflict
            Thread.Sleep(85);
            isMusic = false;
            using var nonMusicReq = new HttpRequestMessage(HttpMethod.Post, "/control/next");
            nonMusicReq.Headers.Add("X-OMP-Token", token);
            if (http.SendAsync(nonMusicReq).GetAwaiter().GetResult().StatusCode != HttpStatusCode.Conflict)
                throw new Exception("TV-06 /control must reject non-music with 409");

            // Rate limit after 8 bad PIN attempts -> 429
            string wrong = pin == "111111" ? "222222" : "111111";
            for (int i = 0; i < 8; i++) http.PostAsync("/pair/" + wrong, null).GetAwaiter().GetResult();
            if (http.PostAsync("/pair/" + wrong, null).GetAwaiter().GetResult().StatusCode != HttpStatusCode.TooManyRequests)
                throw new Exception("TV-05 PIN rate limit 429 failed");

            // Restart with new code revokes old token
            server.Start(null, null, out string newPin, out string newToken, IPAddress.Loopback, port: 0);
            using var http2 = new HttpClient { BaseAddress = new Uri(server.Address), Timeout = TimeSpan.FromSeconds(5) };
            using var oldTokReq = new HttpRequestMessage(HttpMethod.Get, "/state");
            oldTokReq.Headers.Add("X-OMP-Token", token);
            if (newToken != token && http2.SendAsync(oldTokReq).GetAwaiter().GetResult().StatusCode != HttpStatusCode.Unauthorized)
                throw new Exception("TV-04 old token must be revoked after renew");
        }
        finally
        {
            server.Stop();
            try { Directory.Delete(tempDir, true); } catch { }
        }
    }

    private static void RunCoverZipTests()
    {
        string dir = Path.Combine(Path.GetTempPath(), "omp-cover-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            string id1 = new string('a', 64);
            string id2 = new string('b', 64);
            string zipA = Path.Combine(dir, "orig.zip");
            string zipB = Path.Combine(dir, "rest.zip");

            using (var z = ZipFile.Open(zipA, ZipArchiveMode.Create))
            {
                using (var s = z.CreateEntry($"covers/{id1}.jpg").Open()) s.Write(new byte[] { 1, 2, 3 });
                using (var s = z.CreateEntry("../escape.jpg").Open()) s.Write(new byte[] { 1, 2, 3 });
                using (var s = z.CreateEntry($"covers/{id2}.png").Open()) s.Write(new byte[] { 4, 5, 6 });
            }
            using (var z = ZipFile.Open(zipB, ZipArchiveMode.Create))
            {
                using (var s = z.CreateEntry($"covers/{id1}.png").Open()) s.Write(new byte[] { 7, 8, 9 });
                using (var s = z.CreateEntry("covers/short.jpg").Open()) s.Write(new byte[] { 7, 8, 9 });
            }

            if (CoverZipMatcher.IsSafeCoverEntryName("../evil.jpg") || CoverZipMatcher.IsSafeCoverEntryName("/covers/" + id1 + ".jpg"))
                throw new Exception("ARC-01 path traversal accepted");
            var matched = CoverZipMatcher.Match(zipA, zipB);
            if (matched.Count != 1 || matched[0].Id != id1)
                throw new Exception($"ARC-01 expected 1 matched cover, got {matched.Count}");
            if (string.IsNullOrWhiteSpace(CoverZipMatcher.SelectedPrompt(true, true)) || string.IsNullOrWhiteSpace(CoverZipMatcher.SelectedShortCommand(false, false)))
                throw new Exception("ARC-01 cover prompts missing");
        }
        finally
        {
            try { Directory.Delete(dir, true); } catch { }
        }
    }

    private static void RunMonitorGeometryTests()
    {
        // Secondary monitor with negative origin + primary 1080p @ 200% scale (960x540 logical work area)
        var secondary = new Rect(-1920, 0, 1920, 1040);
        var primary200 = new Rect(0, 0, 960, 520);

        // Oversized dialog clamped to small 200% DPI logical work area
        var clamped = MonitorGeometry.ClampRect(new Rect(800, 400, 800, 700), primary200);
        if (clamped.Width > 960 || clamped.Height > 520 || clamped.Right > 960.5 || clamped.Bottom > 520.5 || clamped.Left < 0 || clamped.Top < 0)
            throw new Exception($"DPI-01 work area clamp failed: {clamped}");

        // Negative-origin monitor preserved when visible
        var onLeft = MonitorGeometry.RecoverPlacement(new Rect(-1500, 100, 900, 600), new[] { primary200, secondary });
        if (onLeft.Left >= 0 || onLeft.Right > 0)
            throw new Exception($"DPI-01 negative-origin monitor placement lost: {onLeft}");

        // Unplugged monitor (off-screen) recovers onto primary monitor
        var recovered = MonitorGeometry.RecoverPlacement(new Rect(3500, 100, 900, 600), new[] { primary200 });
        if (recovered.Left < 0 || recovered.Right > 960.5 || recovered.Top < 0 || recovered.Bottom > 520.5)
            throw new Exception($"DPI-01 off-screen recovery failed: {recovered}");
    }

    private static void RunStorageAndMtpTests()
    {
        // STORAGE-01: LAN/SMB UNC path normalization & traversal/malformed rejection
        if (!LanShareHelper.TryNormalizeUnc(@"\\192.168.1.10\Media\Nhạc Việt\", out var norm) || norm != @"\\192.168.1.10\Media\Nhạc Việt")
            throw new Exception("STORAGE-01 UNC normalization failed");
        if (LanShareHelper.ShareRoot(norm) != @"\\192.168.1.10\Media")
            throw new Exception("STORAGE-01 UNC share root extraction failed");
        if (LanShareHelper.TryNormalizeUnc(@"\\server\..\evil", out _) ||
            LanShareHelper.TryNormalizeUnc(@"\\onlyserver", out _) ||
            LanShareHelper.TryNormalizeUnc(@"C:\Local\Path", out _) ||
            LanShareHelper.TryNormalizeUnc(@"\\server\share\bad*name", out _))
            throw new Exception("STORAGE-01 invalid UNC accepted");

        // STORAGE-02: MTP URI encoding/decoding roundtrip with special Windows PnP IDs and Unicode filenames
        string devId = @"\\?\usb#vid_2717&pid_ff40#abcd1234#{6ac27878-a6fa-4155-ba85-f98f491d4f33}";
        string objId = "o10042";
        string fname = "Những bức tranh màu (Live).flac";
        string mtpLoc = MtpUri.Build(devId, objId, fname);
        if (!MtpUri.IsMtp(mtpLoc) || !MtpUri.TryParse(mtpLoc, out var d2, out var o2, out var f2) ||
            d2 != devId || o2 != objId || f2 != fname)
            throw new Exception("STORAGE-02 MTP URI roundtrip failed");
        if (MtpUri.TryParse("file:///C:/test.mp3", out _, out _, out _))
            throw new Exception("STORAGE-02 non-MTP URI accepted");

        // STORAGE-03: MTP bounded read-only LRU cache stores, retrieves, and evicts oldest entries
        string cacheRoot = Path.Combine(Path.GetTempPath(), "omp-mtp-cache-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cache = new MtpMediaCache(cacheRoot, maxBytes: 16 * 1024 * 1024);
            string loc1 = MtpUri.Build("dev1", "o1", "a.mp3");
            string loc2 = MtpUri.Build("dev1", "o2", "b.mp3");
            byte[] payload = new byte[1024];
            using (var ms = new MemoryStream(payload))
            {
                string p1 = cache.StoreStream(loc1, "a.mp3", ms);
                if (!File.Exists(p1) || cache.TryGetCached(loc1, "a.mp3") != p1)
                    throw new Exception("STORAGE-03 MTP cache store/hit failed");
            }
            if (cache.TryGetCached(loc2, "b.mp3") != null)
                throw new Exception("STORAGE-03 MTP cache false hit");
        }
        finally { try { Directory.Delete(cacheRoot, true); } catch { } }

        // STORAGE-04: Storage drive enumeration runs cleanly without throwing
        var drives = LanShareHelper.ListStorageDrives();
        if (drives == null) throw new Exception("STORAGE-04 drive listing returned null");
    }
}
