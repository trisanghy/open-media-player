using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace OpenMediaPlayer;

internal enum SlideshowStepOutcome { Committed, Queued, Stopped, BoundaryReset, Ignored }

internal record SlideshowFrame(int Index, int Span, Entry Primary, Entry? Companion, string Effect, long Generation);

/// <summary>
/// Deterministic, bounded, generation-guarded slideshow navigation engine.
/// Ports Mac LAB semantics + bounded signed step queue (-8..+8), serial transition
/// gate, direction-preserving queue drain, portrait-pair history stack, and non-loop
/// boundary gate reset so rapid Next/Prev/swipe inputs never stutter or freeze.
/// </summary>
internal sealed class SlideshowNavigator
{
    public const int MaxPendingSteps = 8;
    public const int DefaultGateMilliseconds = 80;

    private readonly List<Entry> rows = new();
    private readonly List<int> frameStarts = new();
    private readonly Dictionary<string, bool> portraitCache = new(StringComparer.OrdinalIgnoreCase);
    private string lastEffect = "";
    private long generation;

    public bool Running { get; private set; }
    public bool Loop { get; set; } = true;
    public bool PairPortraits { get; set; } = true;
    public string EffectPreference { get; set; } = "slide";
    public bool TransitionBusy { get; private set; }
    public int PendingSteps { get; private set; }
    public int CurrentIndex { get; private set; }
    public int CurrentSpan { get; private set; } = 1;
    public long Generation => Interlocked.Read(ref generation);
    public IReadOnlyList<Entry> Rows => rows;
    public Entry? CurrentPrimary => Running && CurrentIndex >= 0 && CurrentIndex < rows.Count ? rows[CurrentIndex] : null;
    public Entry? CurrentCompanion => Running && CurrentSpan == 2 && CurrentIndex + 1 < rows.Count ? rows[CurrentIndex + 1] : null;

    public SlideshowFrame? Start(
        IReadOnlyList<Entry> sourcePhotos,
        Entry current,
        bool shuffle,
        bool loop,
        bool pairPortraits,
        string effectPreference,
        Func<Entry, bool> isPortrait,
        Random? rng = null)
    {
        Stop();
        var list = sourcePhotos.DistinctBy(e => e.Location).ToList();
        if (!list.Any(e => e.Location == current.Location)) list.Insert(0, current);
        if (list.Count == 0) return null;

        if (shuffle && list.Count > 1)
        {
            var random = rng ?? Random.Shared;
            var others = list.Where(e => e.Location != current.Location).OrderBy(_ => random.Next()).ToList();
            list = new List<Entry>(others.Count + 1) { current };
            list.AddRange(others);
        }

        rows.AddRange(list);
        Loop = loop;
        PairPortraits = pairPortraits;
        EffectPreference = string.IsNullOrWhiteSpace(effectPreference) ? "slide" : effectPreference;
        CurrentIndex = Math.Max(0, rows.FindIndex(e => e.Location == current.Location));
        CurrentSpan = ComputeSpan(CurrentIndex, isPortrait);
        Running = true;
        TransitionBusy = false;
        PendingSteps = 0;
        long gen = Interlocked.Increment(ref generation);
        return new SlideshowFrame(CurrentIndex, CurrentSpan, rows[CurrentIndex], CurrentCompanion, "none", gen);
    }

    public void Stop()
    {
        Interlocked.Increment(ref generation);
        Running = false;
        TransitionBusy = false;
        PendingSteps = 0;
        CurrentIndex = 0;
        CurrentSpan = 1;
        rows.Clear();
        frameStarts.Clear();
        portraitCache.Clear();
    }

    public int PeekTargetIndex(int delta)
    {
        if (!Running || rows.Count == 0) return -1;
        int count = rows.Count;
        if (delta < 0)
        {
            if (frameStarts.Count > 0) return frameStarts[^1];
            if (CurrentIndex > 0) return CurrentIndex - 1;
            return Loop ? count - 1 : -1;
        }
        int next = CurrentIndex + Math.Max(1, CurrentSpan);
        if (next >= count) return Loop ? 0 : -1;
        return next;
    }

    public SlideshowStepOutcome RequestStep(
        int delta,
        Func<Entry, bool> isPortrait,
        out SlideshowFrame? committed,
        Random? rng = null)
    {
        committed = null;
        if (!Running || rows.Count == 0)
        {
            Stop();
            return SlideshowStepOutcome.Stopped;
        }
        int direction = delta < 0 ? -1 : 1;
        if (TransitionBusy)
        {
            PendingSteps = Math.Clamp(PendingSteps + direction, -MaxPendingSteps, MaxPendingSteps);
            return SlideshowStepOutcome.Queued;
        }
        TransitionBusy = true;

        int count = rows.Count;
        int target;
        if (direction < 0)
        {
            if (frameStarts.Count > 0)
            {
                target = frameStarts[^1];
                frameStarts.RemoveAt(frameStarts.Count - 1);
            }
            else if (CurrentIndex > 0)
            {
                target = CurrentIndex - 1;
            }
            else if (Loop)
            {
                target = count - 1;
            }
            else
            {
                // Reset gate at non-loop start boundary so navigation never deadlocks.
                TransitionBusy = false;
                PendingSteps = 0;
                return SlideshowStepOutcome.BoundaryReset;
            }
        }
        else
        {
            int next = CurrentIndex + Math.Max(1, CurrentSpan);
            if (next >= count)
            {
                if (!Loop)
                {
                    Stop();
                    return SlideshowStepOutcome.Stopped;
                }
                frameStarts.Clear();
                target = 0;
            }
            else
            {
                if (frameStarts.Count >= 256) frameStarts.RemoveAt(0);
                frameStarts.Add(CurrentIndex);
                target = next;
            }
        }

        CurrentIndex = target;
        CurrentSpan = ComputeSpan(CurrentIndex, isPortrait);
        string effect = ResolveEffect(rng);
        committed = new SlideshowFrame(CurrentIndex, CurrentSpan, rows[CurrentIndex], CurrentCompanion, effect, Generation);
        return SlideshowStepOutcome.Committed;
    }

    /// <summary>
    /// Completes the current transition gate for the exact generation and drains one
    /// queued directional step if pending. Stale completions from prior sessions are ignored.
    /// </summary>
    public SlideshowStepOutcome CompleteGate(
        long expectedGeneration,
        Func<Entry, bool> isPortrait,
        out SlideshowFrame? nextFrame,
        Random? rng = null)
    {
        nextFrame = null;
        if (!Running || expectedGeneration != Generation) return SlideshowStepOutcome.Ignored;
        TransitionBusy = false;
        if (PendingSteps == 0) return SlideshowStepOutcome.Ignored;
        int direction = PendingSteps > 0 ? 1 : -1;
        PendingSteps -= direction;
        return RequestStep(direction, isPortrait, out nextFrame, rng);
    }

    public IReadOnlyList<Entry> NeighborEntries(int radius = 2)
    {
        if (!Running || rows.Count <= 1) return Array.Empty<Entry>();
        var result = new List<Entry>(radius * 2 + 2);
        int count = rows.Count;
        for (int offset = 1; offset <= radius + 1; offset++)
        {
            int forward = CurrentIndex + offset;
            if (forward < count) result.Add(rows[forward]);
            else if (Loop) result.Add(rows[forward % count]);

            int back = CurrentIndex - offset;
            if (back >= 0) result.Add(rows[back]);
            else if (Loop) result.Add(rows[(back % count + count) % count]);
        }
        return result.DistinctBy(e => e.Location).ToList();
    }

    private int ComputeSpan(int index, Func<Entry, bool> isPortrait)
    {
        if (!PairPortraits || index < 0 || index >= rows.Count) return 1;
        return OrderPolicy.Pair(rows, index, e => CachedPortrait(e, isPortrait));
    }

    private bool CachedPortrait(Entry entry, Func<Entry, bool> isPortrait)
    {
        if (portraitCache.TryGetValue(entry.Location, out bool cached)) return cached;
        bool value = false;
        try { value = isPortrait(entry); } catch { value = false; }
        portraitCache[entry.Location] = value;
        return value;
    }

    private string ResolveEffect(Random? rng)
    {
        if (EffectPreference != "random") return EffectPreference;
        var choices = new[] { "fade", "slide", "zoom" }.Where(x => x != lastEffect).ToArray();
        string picked = choices[(rng ?? Random.Shared).Next(choices.Length)];
        lastEffect = picked;
        return picked;
    }
}

/// <summary>
/// Bounded asynchronous background photo decoder with LRU eviction and concurrency cap.
/// Keeps UI thread and external TV presentation responsive during rapid swipes.
/// </summary>
internal sealed class PhotoDecodeCache : IDisposable
{
    public const int MaxCachedImages = 16;
    private readonly object gate = new();
    private readonly Dictionary<string, LinkedListNode<(string Key, BitmapSource Bitmap)>> cache = new(StringComparer.OrdinalIgnoreCase);
    private readonly LinkedList<(string Key, BitmapSource Bitmap)> lru = new();
    private readonly HashSet<string> inFlight = new(StringComparer.OrdinalIgnoreCase);
    private readonly SemaphoreSlim workers = new(4, 4);
    private readonly ConcurrentDictionary<string, bool> portraitCache = new(StringComparer.OrdinalIgnoreCase);

    public int Count { get { lock (gate) return cache.Count; } }

    public BitmapSource? TryGet(string location)
    {
        lock (gate)
        {
            if (!cache.TryGetValue(location, out var node)) return null;
            lru.Remove(node);
            lru.AddFirst(node);
            return node.Value.Bitmap;
        }
    }

    public bool IsPortrait(Entry item)
    {
        if (portraitCache.TryGetValue(item.Location, out bool cached)) return cached;
        bool portrait = false;
        try
        {
            if (item.Uri.IsFile && File.Exists(item.Uri.LocalPath))
            {
                using var fs = File.OpenRead(item.Uri.LocalPath);
                var decoder = BitmapDecoder.Create(fs, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
                if (decoder.Frames.Count > 0)
                {
                    var f = decoder.Frames[0];
                    portrait = f.PixelWidth > 0 && f.PixelHeight > f.PixelWidth;
                }
            }
        }
        catch { portrait = false; }
        portraitCache[item.Location] = portrait;
        return portrait;
    }

    public Task<BitmapSource?> DecodeAsync(Entry item, int maxPixelWidth = 1920, CancellationToken ct = default)
    {
        if (TryGet(item.Location) is BitmapSource hit) return Task.FromResult<BitmapSource?>(hit);
        if (!item.Uri.IsFile || !File.Exists(item.Uri.LocalPath)) return Task.FromResult<BitmapSource?>(null);
        return Task.Run(async () =>
        {
            await workers.WaitAsync(ct);
            try
            {
                if (TryGet(item.Location) is BitmapSource again) return again;
                using var fs = File.OpenRead(item.Uri.LocalPath);
                var bmp = new BitmapImage();
                bmp.BeginInit();
                bmp.CacheOption = BitmapCacheOption.OnLoad;
                bmp.DecodePixelWidth = maxPixelWidth;
                bmp.StreamSource = fs;
                bmp.EndInit();
                bmp.Freeze();
                portraitCache[item.Location] = bmp.PixelWidth > 0 && bmp.PixelHeight > bmp.PixelWidth;
                Store(item.Location, bmp);
                return (BitmapSource?)bmp;
            }
            catch { return null; }
            finally { workers.Release(); }
        }, ct);
    }

    public void Warm(IEnumerable<Entry> entries, CancellationToken ct = default)
    {
        foreach (var entry in entries)
        {
            if (!entry.Uri.IsFile || TryGet(entry.Location) != null) continue;
            lock (gate)
            {
                if (inFlight.Count >= 4 || !inFlight.Add(entry.Location)) continue;
            }
            var target = entry;
            _ = Task.Run(async () =>
            {
                try { await DecodeAsync(target, 1920, ct); }
                catch (Exception ex) { System.Diagnostics.Debug.WriteLine("Slideshow prefetch decode failed: " + ex.Message); }
                finally { lock (gate) inFlight.Remove(target.Location); }
            }, ct);
        }
    }

    public void Clear()
    {
        lock (gate)
        {
            cache.Clear();
            lru.Clear();
            inFlight.Clear();
        }
        portraitCache.Clear();
    }

    private void Store(string key, BitmapSource bitmap)
    {
        lock (gate)
        {
            if (cache.TryGetValue(key, out var existing))
            {
                lru.Remove(existing);
                cache.Remove(key);
            }
            var node = new LinkedListNode<(string, BitmapSource)>((key, bitmap));
            lru.AddFirst(node);
            cache[key] = node;
            while (cache.Count > MaxCachedImages && lru.Last is LinkedListNode<(string Key, BitmapSource Bitmap)> tail)
            {
                lru.RemoveLast();
                cache.Remove(tail.Value.Key);
            }
        }
    }

    public void Dispose()
    {
        Clear();
        workers.Dispose();
    }
}

sealed partial class MainWindow
{
    private readonly SlideshowNavigator slideshowNavigator = new();
    private readonly PhotoDecodeCache photoDecodeCache = new();
    private CancellationTokenSource? slideshowDecodeCts;
    private BitmapSource? currentSlidePrimaryBitmap;
    private BitmapSource? currentSlideCompanionBitmap;
    private long castPhotoGeneration;

    // Photo fullscreen floating overlay controls
    private Border? photoFullscreenToolbar;
    private readonly DispatcherTimer photoIdleTimer = new() { Interval = TimeSpan.FromMilliseconds(350) };
    private DateTime photoFullscreenActivity = DateTime.UtcNow;
    private bool photoToolbarVisible;
    private Button? photoFsPlayButton;

    internal bool SlideshowActive => slideshowNavigator.Running || slideshowTimer.IsEnabled;

    private List<Entry> AvailableSlideshowPhotos()
    {
        var list = NavigationList().Where(e => e.Kind == "Photos" && e.Uri.IsFile && File.Exists(e.Uri.LocalPath)).DistinctBy(e => e.Location).ToList();
        if (current?.Kind == "Photos" && current.Uri.IsFile && File.Exists(current.Uri.LocalPath) && !list.Any(e => e.Location == current.Location))
            list.Insert(0, current);
        return list;
    }

    internal void StartSlideshowEngine()
    {
        if (current?.Kind != "Photos") return;
        var photos = AvailableSlideshowPhotos();
        if (photos.Count == 0) return;

        slideshowDecodeCts?.Cancel();
        slideshowDecodeCts = new CancellationTokenSource();
        var frame = slideshowNavigator.Start(
            photos,
            current,
            prefs.SlideshowShuffle,
            prefs.SlideshowLoop,
            prefs.SlideshowPairPortraits,
            prefs.SlideshowEffect,
            photoDecodeCache.IsPortrait);
        if (frame == null) return;

        slideshowTimer.Interval = TimeSpan.FromSeconds(Math.Clamp(prefs.SlideshowSeconds, 1, 120));
        slideshowTimer.Start();
        photoDecodeCache.Warm(slideshowNavigator.NeighborEntries(2), slideshowDecodeCts.Token);
        _ = PresentSlideshowFrameAsync(frame, transition: false);
        if (backgroundMedia == null && prefs.SlideshowMusic.Count > 0) NextPhotoMusic();
        UpdatePhotoFsPlayGlyph();
        UpdateSleepAndPower();
    }

    internal void StopSlideshowEngine()
    {
        slideshowTimer.Stop();
        slideshowNavigator.Stop();
        slideshowDecodeCts?.Cancel();
        slideshowDecodeCts = null;
        currentSlidePrimaryBitmap = null;
        currentSlideCompanionBitmap = null;
        StopPhotoMusic();
        ClearSlideshowVisuals();
        UpdatePhotoFsPlayGlyph();
        SyncTvDisplay();
        UpdateSleepAndPower();
    }

    internal void StepSlideshowEngine(int direction)
    {
        if (!slideshowNavigator.Running || current?.Kind != "Photos")
        {
            StopSlideshowEngine();
            return;
        }
        var outcome = slideshowNavigator.RequestStep(direction, photoDecodeCache.IsPortrait, out var frame);
        if (outcome == SlideshowStepOutcome.Stopped)
        {
            StopSlideshowEngine();
            return;
        }
        if (outcome == SlideshowStepOutcome.BoundaryReset)
        {
            ResetSlideshowAutoTimer();
            return;
        }
        if (outcome != SlideshowStepOutcome.Committed || frame == null) return;

        ResetSlideshowAutoTimer();
        CommitSlideshowFrameAndScheduleGate(frame);
    }

    private void CommitSlideshowFrameAndScheduleGate(SlideshowFrame frame)
    {
        long gen = frame.Generation;
        current = frame.Primary;
        if (!queue.Any(e => e.Location == frame.Primary.Location)) queue.Add(frame.Primary);
        if (slideshowDecodeCts != null)
            photoDecodeCache.Warm(slideshowNavigator.NeighborEntries(2), slideshowDecodeCts.Token);
        _ = PresentSlideshowFrameAsync(frame, transition: true);

        var gateTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(SlideshowNavigator.DefaultGateMilliseconds) };
        gateTimer.Tick += (_, _) =>
        {
            gateTimer.Stop();
            if (closing || !slideshowNavigator.Running) return;
            var nextOutcome = slideshowNavigator.CompleteGate(gen, photoDecodeCache.IsPortrait, out var nextFrame);
            if (nextOutcome == SlideshowStepOutcome.Stopped) { StopSlideshowEngine(); return; }
            if (nextOutcome == SlideshowStepOutcome.BoundaryReset) { ResetSlideshowAutoTimer(); return; }
            if (nextOutcome == SlideshowStepOutcome.Committed && nextFrame != null)
            {
                ResetSlideshowAutoTimer();
                CommitSlideshowFrameAndScheduleGate(nextFrame);
            }
        };
        gateTimer.Start();
    }

    private void ResetSlideshowAutoTimer()
    {
        if (!slideshowNavigator.Running) return;
        slideshowTimer.Stop();
        slideshowTimer.Interval = TimeSpan.FromSeconds(Math.Clamp(prefs.SlideshowSeconds, 1, 120));
        slideshowTimer.Start();
    }

    private async Task PresentSlideshowFrameAsync(SlideshowFrame frame, bool transition)
    {
        var ct = slideshowDecodeCts?.Token ?? CancellationToken.None;
        try
        {
            var firstTask = photoDecodeCache.DecodeAsync(frame.Primary, 1920, ct);
            var secondTask = frame.Companion != null ? photoDecodeCache.DecodeAsync(frame.Companion, 1920, ct) : Task.FromResult<BitmapSource?>(null);
            await Task.WhenAll(firstTask, secondTask);
            if (closing || ct.IsCancellationRequested || frame.Generation != slideshowNavigator.Generation || current?.Location != frame.Primary.Location)
                return;

            var first = firstTask.Result;
            var second = secondTask.Result;
            if (first == null)
            {
                status.Text = L("Could not decode photo: ", "Không đọc được ảnh: ") + frame.Primary.Name;
                return;
            }
            currentSlidePrimaryBitmap = first;
            currentSlideCompanionBitmap = second;

            var bg = new SolidColorBrush(ParseSlideColor(prefs.SlideshowBackground));
            bg.Freeze();
            var visual = new DrawingVisual();
            double ratio = screen.ActualHeight > 0 ? screen.ActualWidth / screen.ActualHeight : 16.0 / 9;
            int width = 1920, height = (int)Math.Clamp(1920 / Math.Clamp(ratio, .5, 4), 480, 2160);
            using (var dc = visual.RenderOpen())
            {
                dc.DrawRectangle(bg, null, new Rect(0, 0, width, height));
                void Draw(BitmapSource bitmap, double x, double w)
                {
                    var scale = Math.Min(w / bitmap.PixelWidth, (height - 24.0) / bitmap.PixelHeight);
                    double bw = bitmap.PixelWidth * scale, bh = bitmap.PixelHeight * scale;
                    var rect = new Rect(x + (w - bw) / 2, (height - bh) / 2, bw, bh);
                    double r = Math.Clamp(prefs.SlideshowCornerRadius, 0, 32) * 1.5;
                    dc.PushClip(new RectangleGeometry(rect, r, r));
                    dc.DrawImage(bitmap, rect);
                    dc.Pop();
                }
                if (second == null) Draw(first, 12, width - 24);
                else { Draw(first, 12, width / 2 - 18); Draw(second, width / 2 + 6, width / 2 - 18); }
            }
            var composed = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
            composed.Render(visual);
            composed.Freeze();

            if (closing || frame.Generation != slideshowNavigator.Generation) return;
            image.Source = composed;
            status.Text = frame.Primary.Name + (frame.Companion != null ? " + " + frame.Companion.Name : "");
            if (transition && EffectsEnabled && frame.Effect != "none")
            {
                var duration = TimeSpan.FromSeconds(Math.Clamp(prefs.SlideshowTransitionSeconds, .2, 1.5));
                if (frame.Effect == "fade") image.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(.15, 1, duration) { FillBehavior = FillBehavior.Stop });
                if (frame.Effect == "slide") photoPan.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(Math.Min(160, screen.ActualWidth * .22), 0, duration) { FillBehavior = FillBehavior.Stop });
                if (frame.Effect == "zoom")
                {
                    var a = new DoubleAnimation(.92, 1, duration) { FillBehavior = FillBehavior.Stop };
                    photoScale.BeginAnimation(ScaleTransform.ScaleXProperty, a);
                    photoScale.BeginAnimation(ScaleTransform.ScaleYProperty, a);
                }
            }
            SyncTvDisplay();
            if (castName.Length > 0 && castPhotoPlayer != null) SendCastPhotoAsync(composed);
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) { status.Text = ex.Message; }
    }

    private void ClearSlideshowVisuals()
    {
        image.BeginAnimation(UIElement.OpacityProperty, null);
        photoPan.BeginAnimation(TranslateTransform.XProperty, null);
        photoScale.BeginAnimation(ScaleTransform.ScaleXProperty, null);
        photoScale.BeginAnimation(ScaleTransform.ScaleYProperty, null);
        if (current?.Kind == "Photos" && current.Uri.IsFile && File.Exists(current.Uri.LocalPath))
        {
            var target = current;
            _ = Task.Run(async () =>
            {
                var bmp = await photoDecodeCache.DecodeAsync(target, 1920);
                if (bmp != null)
                    await Dispatcher.InvokeAsync(() => { if (!closing && !slideshowNavigator.Running && current?.Location == target.Location) image.Source = bmp; });
            });
        }
    }

    /// <summary>
    /// Off-UI-thread JPEG encoding and generation-guarded coalesced delivery to VLC Chromecast
    /// so rapid photo swiping never freezes the UI thread.
    /// </summary>
    internal void SendCastPhotoAsync(BitmapSource? explicitBitmap = null)
    {
        if (castName.Length == 0 || castPhotoPlayer == null || current?.Kind != "Photos") return;
        var bitmap = explicitBitmap ?? image.Source as BitmapSource;
        if (bitmap == null) { FailCast(I18n.T("Cannot prepare Cast photo")); return; }
        if (!bitmap.IsFrozen && bitmap.CanFreeze) bitmap.Freeze();
        long gen = Interlocked.Increment(ref castPhotoGeneration);
        var path = Path.Combine(Path.GetTempPath(), "omp-cast-" + Guid.NewGuid().ToString("N") + ".jpg");
        _ = Task.Run(() =>
        {
            try
            {
                var encoder = new JpegBitmapEncoder { QualityLevel = 88 };
                encoder.Frames.Add(BitmapFrame.Create(bitmap));
                using (var output = File.Create(path)) encoder.Save(output);
                if (gen != Interlocked.Read(ref castPhotoGeneration))
                {
                    try { File.Delete(path); } catch (Exception deleteEx) { System.Diagnostics.Debug.WriteLine("Cast temp photo cleanup failed: " + deleteEx.Message); }
                    return;
                }
                Dispatcher.BeginInvoke(new Action(() =>
                {
                    if (closing || gen != Interlocked.Read(ref castPhotoGeneration) || castName.Length == 0 || castPhotoPlayer == null)
                    {
                        try { File.Delete(path); } catch (Exception deleteEx) { System.Diagnostics.Debug.WriteLine("Cast temp photo cleanup failed: " + deleteEx.Message); }
                        return;
                    }
                    try
                    {
                        castPhotoPlayer.Stop();
                        castPhotoMedia?.Dispose();
                        if (castPhotoPath != null) try { File.Delete(castPhotoPath); } catch (Exception deleteEx) { System.Diagnostics.Debug.WriteLine("Previous cast photo cleanup failed: " + deleteEx.Message); }
                        castPhotoPath = path;
                        castPhotoMedia = new LibVLCSharp.Shared.Media(engine, new Uri(castPhotoPath));
                        castPhotoMedia.AddOption(":image-duration=-1");
                        castPhotoMedia.AddOption(":image-fps=25/1");
                        castDeadline = DateTime.UtcNow.AddSeconds(25);
                        castStatus = I18n.T("Connecting to Cast device");
                        if (!castPhotoPlayer.Play(castPhotoMedia)) FailCast(I18n.T("Photo Cast failed"));
                    }
                    catch (Exception ex) { FailCast(ex.Message); }
                }));
            }
            catch (Exception ex)
            {
                try { File.Delete(path); } catch (Exception deleteEx) { System.Diagnostics.Debug.WriteLine("Cast temp photo cleanup failed: " + deleteEx.Message); }
                Dispatcher.BeginInvoke(new Action(() => { if (gen == Interlocked.Read(ref castPhotoGeneration)) FailCast(ex.Message); }));
            }
        });
    }

    internal void ShowSlideshowSheet()
    {
        if (SlideshowActive) { StopSlideshowEngine(); return; }
        var photos = AvailableSlideshowPhotos();
        var win = new Window
        {
            Title = L("Slideshow", "Trình chiếu"),
            Owner = this,
            Width = 520,
            Height = 560,
            MinWidth = 420,
            MinHeight = 380,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ShowInTaskbar = false
        };
        var root = new DockPanel { Margin = new Thickness(18) };
        win.Content = root;

        var header = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 12) };
        DockPanel.SetDock(header, Dock.Top);
        var badge = new Border { Width = 38, Height = 38, CornerRadius = new CornerRadius(10), Background = selectionAccent, Child = new Viewbox { Width = 20, Height = 20, SnapsToDevicePixels = true, UseLayoutRounding = true, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Child = new Canvas { Width = 24, Height = 24, SnapsToDevicePixels = true, UseLayoutRounding = true, Children = { new System.Windows.Shapes.Path { Data = Geometry.Parse("M3,5 L21,5 L21,19 L3,19 Z M8,10 A1.5,1.5 0 1,1 7.99,10 Z M21,15 L16,10 L5,19"), Stroke = accent, StrokeThickness = 1.8, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round, SnapsToDevicePixels = true, UseLayoutRounding = true } } } } };
        var headText = new StackPanel { Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
        headText.Children.Add(new TextBlock { Text = L("Slideshow", "Trình chiếu"), FontSize = 18, FontWeight = FontWeights.SemiBold, Foreground = ink });
        headText.Children.Add(new TextBlock { Text = I18n.T("{0} photos in the current collection", photos.Count.ToString()), FontSize = 12, Foreground = mutedInk });
        header.Children.Add(badge); header.Children.Add(headText);
        root.Children.Add(header);

        bool startNow = false;
        var footer = new DockPanel { Margin = new Thickness(0, 12, 0, 0) };
        DockPanel.SetDock(footer, Dock.Bottom);
        var cancelBtn = B(L("Cancel", "Hủy"), () => win.Close());
        var startBtn = B(L("Start slideshow", "Bắt đầu trình chiếu"), () => { startNow = true; win.Close(); });
        startBtn.Background = accent; startBtn.Foreground = accentInk; startBtn.FontWeight = FontWeights.SemiBold; startBtn.IsEnabled = photos.Count >= 2;
        DockPanel.SetDock(cancelBtn, Dock.Left);
        DockPanel.SetDock(startBtn, Dock.Right);
        footer.Children.Add(cancelBtn);
        footer.Children.Add(new FrameworkElement());
        footer.Children.Add(startBtn);
        root.Children.Add(footer);

        var body = new StackPanel();
        var card = new Border { Background = panel, BorderBrush = outline, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 6, 14, 6), Child = body };
        root.Children.Add(new ScrollViewer { Content = card, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled });

        void Sep() { if (body.Children.Count > 0) body.Children.Add(new Border { Height = 1, Background = outline, Opacity = 0.55 }); }
        void AddRow(string title, UIElement ctrl, string detail = "")
        {
            Sep();
            var g = new Grid { Margin = new Thickness(0, 8, 0, 8) };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var lbl = new StackPanel { Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center };
            lbl.Children.Add(new TextBlock { Text = title, Foreground = ink, TextWrapping = TextWrapping.Wrap });
            if (detail.Length > 0) lbl.Children.Add(new TextBlock { Text = detail, Foreground = mutedInk, FontSize = 11, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 2, 0, 0) });
            g.Children.Add(lbl); Grid.SetColumn(ctrl, 1); g.Children.Add(ctrl); body.Children.Add(g);
        }
        void AddSwitch(string title, bool val, Action<bool> set, string detail = "")
        {
            var cb = new CheckBox { IsChecked = val, VerticalAlignment = VerticalAlignment.Center };
            PopupTheme.StyleSwitch(cb, accent, buttonFill, ink);
            cb.Checked += (_, _) => { set(true); prefs.Save(); };
            cb.Unchecked += (_, _) => { set(false); prefs.Save(); };
            AddRow(title, cb, detail);
        }

        var timePresets = new[] { 2.0, 3, 5, 8, 10, 15, 30, 60 }.Select(s => new KeyValuePair<double, string>(s, I18n.T("{0} seconds", ((int)s).ToString()))).ToArray();
        var timeCombo = new ComboBox { Width = 140, ItemsSource = timePresets, DisplayMemberPath = "Value", SelectedValuePath = "Key", SelectedValue = timePresets.OrderBy(x => Math.Abs(x.Key - prefs.SlideshowSeconds)).First().Key };
        PopupTheme.StyleCombo(timeCombo, surface, ink, outline, selectionAccent);
        timeCombo.SelectionChanged += (_, _) => { if (timeCombo.SelectedValue is double s) { prefs.SlideshowSeconds = s; prefs.Save(); } };
        AddRow(I18n.T("Time per photo"), timeCombo);

        AddSwitch(I18n.T("Shuffle photos"), prefs.SlideshowShuffle, v => prefs.SlideshowShuffle = v);
        AddSwitch(I18n.T("Loop slideshow"), prefs.SlideshowLoop, v => prefs.SlideshowLoop = v);
        AddSwitch(I18n.T("Start in fullscreen"), prefs.SlideshowFullscreen, v => prefs.SlideshowFullscreen = v);

        var effects = new[] { new KeyValuePair<string, string>("none", I18n.T("None")), new("fade", I18n.T("Fade")), new("slide", L("Slide", "Trượt")), new("zoom", L("Zoom", "Thu phóng")), new("random", L("Random", "Ngẫu nhiên")) };
        var effectCombo = new ComboBox { Width = 140, ItemsSource = effects, DisplayMemberPath = "Value", SelectedValuePath = "Key", SelectedValue = prefs.SlideshowEffect };
        PopupTheme.StyleCombo(effectCombo, surface, ink, outline, selectionAccent);
        var durPresets = new[] { 0.2, 0.35, 0.5, 0.75, 1.0, 1.5 }.Select(s => new KeyValuePair<double, string>(s, s.ToString("0.##") + " s")).ToArray();
        var durCombo = new ComboBox { Width = 140, ItemsSource = durPresets, DisplayMemberPath = "Value", SelectedValuePath = "Key", SelectedValue = durPresets.OrderBy(x => Math.Abs(x.Key - prefs.SlideshowTransitionSeconds)).First().Key, IsEnabled = prefs.SlideshowEffect != "none" };
        PopupTheme.StyleCombo(durCombo, surface, ink, outline, selectionAccent);
        effectCombo.SelectionChanged += (_, _) => { if (effectCombo.SelectedValue is string v) { prefs.SlideshowEffect = v; prefs.Save(); durCombo.IsEnabled = v != "none"; } };
        durCombo.SelectionChanged += (_, _) => { if (durCombo.SelectedValue is double v) { prefs.SlideshowTransitionSeconds = v; prefs.Save(); } };
        AddRow(L("Photo transition", "Hiệu ứng chuyển ảnh"), effectCombo);
        AddRow(L("Transition duration", "Thời gian chuyển cảnh"), durCombo);

        // Background color swatch presets + custom hex editor
        var swatchPanel = new WrapPanel { VerticalAlignment = VerticalAlignment.Center };
        var swatchPreview = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(11), BorderBrush = outline, BorderThickness = new Thickness(1), Background = new SolidColorBrush(ParseSlideColor(prefs.SlideshowBackground)), Margin = new Thickness(0, 0, 6, 0) };
        swatchPanel.Children.Add(swatchPreview);
        foreach (var hex in new[] { "#000000", "#101014", "#1C1B24", "#18222F", "#1B2620", "#F4F2EE" })
        {
            var colorHex = hex;
            var dot = new Button { Width = 20, Height = 20, Padding = new Thickness(0), Margin = new Thickness(2), Background = new SolidColorBrush(ParseSlideColor(colorHex)), BorderBrush = outline, BorderThickness = new Thickness(1), ToolTip = colorHex };
            dot.Click += (_, _) => { prefs.SlideshowBackground = colorHex; prefs.Save(); swatchPreview.Background = new SolidColorBrush(ParseSlideColor(colorHex)); };
            swatchPanel.Children.Add(dot);
        }
        swatchPanel.Children.Add(B(L("Custom…", "Tùy chỉnh…"), () => { EditSlideshowBackground(win); swatchPreview.Background = new SolidColorBrush(ParseSlideColor(prefs.SlideshowBackground)); }));
        AddRow(L("Slideshow background", "Màu nền trình chiếu"), swatchPanel);

        var radiusSlider = new Slider { Minimum = 0, Maximum = 32, TickFrequency = 1, IsSnapToTickEnabled = true, Width = 140, Value = Math.Clamp(prefs.SlideshowCornerRadius, 0, 32), VerticalAlignment = VerticalAlignment.Center };
        StyleMacSlider(radiusSlider);
        var radiusVal = new TextBlock { Text = Math.Round(radiusSlider.Value) + " px", Foreground = mutedInk, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 0, 0), Width = 38 };
        radiusSlider.ValueChanged += (_, _) => { prefs.SlideshowCornerRadius = radiusSlider.Value; prefs.Save(); radiusVal.Text = Math.Round(radiusSlider.Value) + " px"; };
        var radiusRow = new StackPanel { Orientation = Orientation.Horizontal, Children = { radiusSlider, radiusVal } };
        AddRow(L("Photo corner radius", "Bo góc ảnh"), radiusRow);

        AddSwitch(L("Pair portrait photos", "Ghép hai ảnh dọc"), prefs.SlideshowPairPortraits, v => prefs.SlideshowPairPortraits = v, L("Show two consecutive portrait photos side by side without cropping.", "Hiển thị hai ảnh dọc cạnh nhau không cắt khung."));

        var musicRow = new WrapPanel();
        var musicLabel = new TextBlock { Text = prefs.SlideshowMusic.Count > 0 ? L("{0} tracks", "{0} bài").Replace("{0}", prefs.SlideshowMusic.Count.ToString()) : L("None", "Không có"), Foreground = mutedInk, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 8, 0) };
        musicRow.Children.Add(musicLabel);
        musicRow.Children.Add(B(L("Choose music…", "Chọn nhạc…"), () => { ChoosePhotoMusic(); musicLabel.Text = prefs.SlideshowMusic.Count > 0 ? L("{0} tracks", "{0} bài").Replace("{0}", prefs.SlideshowMusic.Count.ToString()) : L("None", "Không có"); }));
        if (prefs.SlideshowMusic.Count > 0)
            musicRow.Children.Add(B(L("Clear", "Xóa"), () => { prefs.SlideshowMusic.Clear(); prefs.Save(); musicLabel.Text = L("None", "Không có"); }));
        AddRow(L("Background music", "Nhạc nền"), musicRow);

        AddSwitch(I18n.T("Start slideshow on launch"), prefs.SlideshowAutoStart, v => prefs.SlideshowAutoStart = v);

        PopupTheme.Apply(win);
        win.ShowDialog();
        if (startNow)
        {
            if (prefs.SlideshowFullscreen && !photoFocus) EnterPhotoFullscreen();
            StartSlideshowEngine();
        }
    }

    internal void EnsurePhotoFullscreenToolbar()
    {
        if (photoFullscreenToolbar != null) return;
        var row = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        Button MakeBtn(string glyph, string tip, Action action)
        {
            var b = IconButton(glyph, tip, () => { WakePhotoToolbar(); action(); });
            b.Foreground = Brushes.White;
            b.Content = Glyph(glyph, Brushes.White);
            b.Margin = new Thickness(3, 0, 3, 0);
            return b;
        }
        row.Children.Add(MakeBtn("previous", "Previous", Previous));
        photoFsPlayButton = MakeBtn("play", "Slideshow", () => { if (SlideshowActive) StopSlideshowEngine(); else StartSlideshowEngine(); });
        row.Children.Add(photoFsPlayButton);
        row.Children.Add(MakeBtn("next", "Next", Next));
        row.Children.Add(MakeBtn("settings", "Slideshow", ShowSlideshowSheet));
        row.Children.Add(MakeBtn("refresh", "Rotate photo", () => { RotatePhoto(90); SyncTvDisplay(); }));
        row.Children.Add(MakeBtn("cast", "Cast / AirPlay", ShowTvAndCastOutputDialog));
        row.Children.Add(MakeBtn("timer", "Sleep timer", ShowSleepTimer));
        row.Children.Add(MakeBtn("unfull", "Exit fullscreen", ExitPhotoFullscreen));

        photoFullscreenToolbar = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(204, 14, 15, 22)),
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(14, 8, 14, 8),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Bottom,
            Margin = new Thickness(0, 0, 0, 24),
            Visibility = Visibility.Collapsed,
            Child = row
        };
        Panel.SetZIndex(photoFullscreenToolbar, 40);
        screen.Children.Add(photoFullscreenToolbar);
        screen.PreviewMouseMove += (_, _) => { if (photoFocus) WakePhotoToolbar(); };
        photoIdleTimer.Tick += (_, _) =>
        {
            if (!photoFocus) { photoIdleTimer.Stop(); SetPhotoToolbar(false); return; }
            if (photoFullscreenToolbar?.IsMouseOver == true) { WakePhotoToolbar(); return; }
            if (photoToolbarVisible && (DateTime.UtcNow - photoFullscreenActivity).TotalSeconds >= 2.5)
                SetPhotoToolbar(false);
        };
    }

    private void UpdatePhotoFsPlayGlyph()
    {
        if (photoFsPlayButton != null)
            photoFsPlayButton.Content = Glyph(SlideshowActive ? "pause" : "play", Brushes.White);
    }

    internal void WakePhotoToolbar()
    {
        if (!photoFocus) return;
        EnsurePhotoFullscreenToolbar();
        UpdatePhotoFsPlayGlyph();
        photoFullscreenActivity = DateTime.UtcNow;
        SetPhotoToolbar(true);
    }

    internal void SetPhotoToolbar(bool show)
    {
        if (photoFullscreenToolbar == null || photoToolbarVisible == show) return;
        photoToolbarVisible = show;
        photoFullscreenToolbar.BeginAnimation(UIElement.OpacityProperty, null);
        if (show)
        {
            photoFullscreenToolbar.Visibility = Visibility.Visible;
            photoFullscreenToolbar.IsHitTestVisible = true;
            photoFullscreenToolbar.Opacity = 1;
            if (EffectsEnabled) photoFullscreenToolbar.BeginAnimation(UIElement.OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromMilliseconds(180)));
        }
        else
        {
            photoFullscreenToolbar.IsHitTestVisible = false;
            if (EffectsEnabled)
            {
                var fade = new DoubleAnimation(1, 0, TimeSpan.FromMilliseconds(180));
                fade.Completed += (_, _) => { if (!photoToolbarVisible && photoFullscreenToolbar != null) photoFullscreenToolbar.Visibility = Visibility.Collapsed; };
                photoFullscreenToolbar.BeginAnimation(UIElement.OpacityProperty, fade);
            }
            else photoFullscreenToolbar.Visibility = Visibility.Collapsed;
        }
    }
}
