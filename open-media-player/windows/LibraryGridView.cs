using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using WImage = System.Windows.Controls.Image;

namespace OpenMediaPlayer;

internal sealed record LibraryRowData(
    Entry[] Items,
    bool IsGrid,
    double CardWidth,
    double ThumbHeight,
    double Gap,
    long Revision);

/// <summary>
/// Recycled virtualized row container used inside the library ListBox's VirtualizingStackPanel.
/// Reuses child card/list controls in-place across tab switches and scrolling so clicking tabs
/// never tears down or reallocates the WPF visual tree.
/// </summary>
internal sealed class LibraryRowHost : Grid
{
    internal static MainWindow? ActiveHost;
    readonly StackPanel gridPanel = new() { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Left };
    readonly List<LibraryCardControl> gridCards = new();
    LibraryListRowControl? listRow;

    public LibraryRowHost()
    {
        HorizontalAlignment = HorizontalAlignment.Stretch;
        Background = Brushes.Transparent;
        Children.Add(gridPanel);
        DataContextChanged += (_, _) => Bind(DataContext as LibraryRowData);
        Unloaded += (_, _) => CancelPending();
    }

    void CancelPending()
    {
        foreach (var card in gridCards) card.Detach();
        listRow?.Detach();
    }

    void Bind(LibraryRowData? row)
    {
        var host = ActiveHost;
        if (host == null || row == null || row.Items.Length == 0)
        {
            CancelPending();
            Visibility = Visibility.Collapsed;
            return;
        }
        Visibility = Visibility.Visible;
        if (!row.IsGrid)
        {
            gridPanel.Visibility = Visibility.Collapsed;
            foreach (var c in gridCards) { c.Detach(); c.Visibility = Visibility.Collapsed; }
            if (listRow == null)
            {
                listRow = new LibraryListRowControl(host);
                Children.Add(listRow);
            }
            listRow.Visibility = Visibility.Visible;
            Margin = new Thickness(0, 0, 0, 4);
            listRow.Bind(row.Items[0]);
            return;
        }

        if (listRow != null) { listRow.Detach(); listRow.Visibility = Visibility.Collapsed; }
        gridPanel.Visibility = Visibility.Visible;
        Margin = new Thickness(0, 0, 0, row.Gap);
        int count = row.Items.Length;
        while (gridCards.Count < count)
        {
            var card = new LibraryCardControl(host);
            gridCards.Add(card);
            gridPanel.Children.Add(card);
        }
        for (int i = 0; i < gridCards.Count; i++)
        {
            var card = gridCards[i];
            if (i < count)
            {
                card.Visibility = Visibility.Visible;
                card.Margin = new Thickness(0, 0, i == count - 1 ? 0 : row.Gap, 0);
                card.Bind(row.Items[i], row.CardWidth, row.ThumbHeight);
            }
            else
            {
                card.Detach();
                card.Visibility = Visibility.Collapsed;
            }
        }
    }
}

internal interface ILibraryTileBinding
{
    string? BoundLocation { get; }
    void RefreshSelection();
    void RefreshSongMetadata(string title, BitmapSource? art);
}

internal sealed class LibraryCardControl : Border, ILibraryTileBinding
{
    static readonly SolidColorBrush BadgeScrim = FreezeBrush(Color.FromArgb(182, 0, 0, 0));
    static readonly SolidColorBrush PlayDiscScrim = FreezeBrush(Color.FromArgb(145, 0, 0, 0));
    static readonly SolidColorBrush HeartPillScrim = FreezeBrush(Color.FromArgb(118, 0, 0, 0));

    static SolidColorBrush FreezeBrush(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }

    readonly MainWindow host;
    readonly Grid visual;
    readonly Border fallbackBg;
    readonly FrameworkElement fallbackMusic, fallbackPhoto, fallbackVideo;
    readonly WImage thumb;
    readonly Border playDisc;
    readonly Border durationPill;
    readonly TextBlock durationText;
    readonly Border heartPill;
    readonly FrameworkElement heartOutline, heartFilled;
    readonly TextBlock titleText, detailText;

    Entry? boundItem;
    CancellationTokenSource? thumbCts;
    double lastClipW, lastClipH;
    bool hovered;

    public string? BoundLocation => boundItem?.Location;

    public LibraryCardControl(MainWindow host)
    {
        this.host = host;
        CornerRadius = new CornerRadius(12);
        BorderThickness = new Thickness(1);
        Padding = new Thickness(6);
        ClipToBounds = true;
        Cursor = Cursors.Hand;
        SnapsToDevicePixels = true;

        var stack = new StackPanel { Orientation = Orientation.Vertical };
        Child = stack;

        visual = new Grid { ClipToBounds = true };
        fallbackBg = new Border { Background = host.GradientBrush, CornerRadius = new CornerRadius(9) };
        visual.Children.Add(fallbackBg);

        fallbackMusic = host.Glyph("music", host.AccentBrush, 28, 1.7);
        fallbackPhoto = host.Glyph("photo", host.AccentBrush, 28, 1.7);
        fallbackVideo = host.Glyph("film", host.AccentBrush, 28, 1.7);
        visual.Children.Add(fallbackMusic);
        visual.Children.Add(fallbackPhoto);
        visual.Children.Add(fallbackVideo);

        thumb = new WImage { Stretch = Stretch.UniformToFill, IsHitTestVisible = false };
        RenderOptions.SetBitmapScalingMode(thumb, BitmapScalingMode.Linear);
        visual.Children.Add(thumb);

        playDisc = new Border
        {
            Width = 36, Height = 36, CornerRadius = new CornerRadius(18),
            Background = PlayDiscScrim, HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center, IsHitTestVisible = false,
            Visibility = Visibility.Collapsed,
            Child = host.Glyph("play", Brushes.White, 16, 1.5)
        };
        visual.Children.Add(playDisc);

        durationText = new TextBlock
        {
            FontSize = 10.5, FontWeight = FontWeights.Medium, Foreground = Brushes.White
        };
        durationPill = new Border
        {
            Background = BadgeScrim, CornerRadius = new CornerRadius(5),
            Padding = new Thickness(5, 2, 5, 2), Margin = new Thickness(0, 0, 6, 6),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
            IsHitTestVisible = false, Visibility = Visibility.Collapsed,
            Child = durationText
        };
        visual.Children.Add(durationPill);

        heartOutline = host.Glyph("heart", Brushes.White, 15, 1.75);
        heartFilled = host.Glyph("heartfill", host.AccentBrush, 15, 1.75);
        var heartGrid = new Grid();
        heartGrid.Children.Add(heartOutline);
        heartGrid.Children.Add(heartFilled);
        heartPill = new Border
        {
            Width = 30, Height = 30, CornerRadius = new CornerRadius(8),
            Background = HeartPillScrim, Margin = new Thickness(0, 6, 6, 0),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top,
            Cursor = Cursors.Hand, Visibility = Visibility.Collapsed,
            ToolTip = I18n.T("Favorites"),
            Child = heartGrid
        };
        heartPill.MouseLeftButtonUp += (_, e) =>
        {
            e.Handled = true;
            if (boundItem is Entry item) host.ToggleFavoriteFromTile(item, this);
        };
        visual.Children.Add(heartPill);

        stack.Children.Add(visual);

        titleText = new TextBlock
        {
            FontSize = 12, FontWeight = FontWeights.Medium, Foreground = host.InkBrush,
            TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(2, 6, 2, 1)
        };
        detailText = new TextBlock
        {
            FontSize = 10.5, Foreground = host.MutedInkBrush,
            TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(2, 0, 2, 1)
        };
        stack.Children.Add(titleText);
        stack.Children.Add(detailText);

        MouseEnter += (_, _) => { hovered = true; UpdateVisualState(); };
        MouseLeave += (_, _) => { hovered = false; UpdateVisualState(); };
        MouseLeftButtonUp += (_, e) =>
        {
            if (e.Handled || boundItem is not Entry item) return;
            e.Handled = true;
            if ((Keyboard.Modifiers & ModifierKeys.Control) != 0) host.ToggleTileSelection(item);
            else _ = host.OpenFromTile(item);
        };
        ContextMenu = new ContextMenu();
        ContextMenuOpening += (_, e) =>
        {
            if (boundItem is not Entry item) { e.Handled = true; return; }
            e.Handled = true;
            var menu = host.BuildTileContextMenu(item);
            menu.PlacementTarget = this;
            menu.IsOpen = true;
        };
    }

    public void Bind(Entry item, double cardWidth, double thumbHeight)
    {
        bool sameItem = boundItem?.Location == item.Location;
        if (!sameItem)
        {
            host.UnregisterTile(this);
            thumbCts?.Cancel();
            thumbCts = null;
            boundItem = item;
            host.RegisterTile(this);
        }

        double w = Math.Max(100, cardWidth);
        double tw = Math.Max(40, w - 14);
        double th = Math.Max(60, thumbHeight);
        if (double.IsNaN(Width) || Math.Abs(Width - w) > 0.5) Width = w;
        if (double.IsNaN(visual.Width) || Math.Abs(visual.Width - tw) > 0.5) visual.Width = tw;
        if (double.IsNaN(visual.Height) || Math.Abs(visual.Height - th) > 0.5) visual.Height = th;
        if (Math.Abs(lastClipW - tw) > 0.5 || Math.Abs(lastClipH - th) > 0.5)
        {
            lastClipW = tw; lastClipH = th;
            var clip = new RectangleGeometry(new Rect(0, 0, tw, th), 9, 9);
            clip.Freeze();
            visual.Clip = clip;
        }

        ToolTip = item.Name;
        titleText.Text = host.TileTitle(item);
        detailText.Text = host.TileDetail(item);
        fallbackMusic.Visibility = item.Kind == "Music" ? Visibility.Visible : Visibility.Collapsed;
        fallbackPhoto.Visibility = item.Kind == "Photos" ? Visibility.Visible : Visibility.Collapsed;
        fallbackVideo.Visibility = item.Kind is not ("Music" or "Photos") ? Visibility.Visible : Visibility.Collapsed;
        playDisc.Visibility = item.Kind == "Videos" ? Visibility.Visible : Visibility.Collapsed;

        UpdateVisualState();

        if (Width <= 130 && MediaThumbnail.TryCachedMicro(item, out var micro) && micro != null) { thumb.Source = micro; durationPill.Visibility = Visibility.Collapsed; } else if (MediaThumbnail.TryCached(item, out var cached))
        {
            thumb.Source = cached.image;
            ApplyDuration(cached.duration);
            if (cached.image == null && item.Kind == "Music") LoadAsync(item, onlySongArt: true);
        }
        else if (!sameItem || thumb.Source == null)
        {
            thumb.Source = null;
            durationPill.Visibility = Visibility.Collapsed;
            LoadAsync(item, onlySongArt: false);
        }
    }

    async void LoadAsync(Entry item, bool onlySongArt)
    {
        thumbCts?.Cancel();
        var cts = new CancellationTokenSource();
        thumbCts = cts;
        var token = cts.Token;
        try
        {
            if (!onlySongArt)
            {
                await host.WaitLibraryScrollIdle(token);
                var result = Width <= 130 ? await MediaThumbnail.GetMicro(item) : await MediaThumbnail.Get(item);
                if (token.IsCancellationRequested || boundItem?.Location != item.Location) return;
                if (result.image != null) thumb.Source = result.image;
                ApplyDuration(result.duration);
                if (result.image != null) return;
            }
            if (item.Kind == "Music")
            {
                var art = await Task.Run(() => SongArtwork.Load(item.Location), token);
                if (!token.IsCancellationRequested && boundItem?.Location == item.Location && art != null)
                    thumb.Source = art;
            }
        }
        catch (OperationCanceledException) { }
        catch { } finally { if (ReferenceEquals(thumbCts, cts)) thumbCts = null; cts.Dispose(); }
    }

    void ApplyDuration(double seconds)
    {
        if (seconds > 0 && !(Width <= 130))
        {
            durationText.Text = MainWindow.FormatMediaTime((long)(seconds * 1000));
            durationPill.Visibility = Visibility.Visible;
        }
        else
        {
            durationPill.Visibility = Visibility.Collapsed;
        }
    }

    public void RefreshSelection() => UpdateVisualState();

    public void RefreshSongMetadata(string title, BitmapSource? art)
    {
        titleText.Text = title;
        if (art != null) thumb.Source = art;
    }

    internal void UpdateVisualState()
    {
        if (boundItem is not Entry item) return;
        bool selected = host.IsTileSelected(item);
        bool favorite = host.IsTileFavorite(item);
        Background = selected ? host.CardSelectedBrush : host.CardNormalBrush;
        BorderBrush = selected ? host.AccentBrush : (hovered ? host.CardHoverBorderBrush : host.CardBorderBrush);
        BorderThickness = new Thickness(selected ? 2 : 1);
        heartPill.Visibility = (hovered || favorite) ? Visibility.Visible : Visibility.Collapsed;
        heartFilled.Visibility = favorite ? Visibility.Visible : Visibility.Collapsed;
        heartOutline.Visibility = favorite ? Visibility.Collapsed : Visibility.Visible;
    }

    public void Detach()
    {
        thumbCts?.Cancel();
        thumbCts = null;
        host.UnregisterTile(this);
        boundItem = null;
        hovered = false;
    }
}

internal sealed class LibraryListRowControl : Border, ILibraryTileBinding
{
    static readonly SolidColorBrush BadgeScrim = FreezeBrush(Color.FromArgb(182, 0, 0, 0));
    static SolidColorBrush FreezeBrush(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }

    readonly MainWindow host;
    readonly WImage thumb;
    readonly FrameworkElement fallbackMusic, fallbackPhoto, fallbackVideo;
    readonly Border durationPill;
    readonly TextBlock durationText, titleText, detailText;
    readonly Border heartBtn;
    readonly FrameworkElement heartOutline, heartFilled;

    Entry? boundItem;
    CancellationTokenSource? thumbCts;
    bool hovered;

    public string? BoundLocation => boundItem?.Location;

    public LibraryListRowControl(MainWindow host)
    {
        this.host = host;
        CornerRadius = new CornerRadius(9);
        BorderThickness = new Thickness(1);
        BorderBrush = Brushes.Transparent;
        Padding = new Thickness(8, 5, 8, 5);
        Cursor = Cursors.Hand;
        HorizontalAlignment = HorizontalAlignment.Stretch;
        SnapsToDevicePixels = true;

        var dock = new DockPanel { LastChildFill = true };
        Child = dock;

        var visual = new Grid { Width = 78, Height = 46, Margin = new Thickness(0, 0, 12, 0), ClipToBounds = true };
        var clip = new RectangleGeometry(new Rect(0, 0, 78, 46), 6, 6);
        clip.Freeze();
        visual.Clip = clip;
        visual.Children.Add(new Border { Background = host.GradientBrush, CornerRadius = new CornerRadius(6) });
        fallbackMusic = host.Glyph("music", host.AccentBrush, 18, 1.65);
        fallbackPhoto = host.Glyph("photo", host.AccentBrush, 18, 1.65);
        fallbackVideo = host.Glyph("film", host.AccentBrush, 18, 1.65);
        visual.Children.Add(fallbackMusic);
        visual.Children.Add(fallbackPhoto);
        visual.Children.Add(fallbackVideo);
        thumb = new WImage { Stretch = Stretch.UniformToFill, IsHitTestVisible = false };
        RenderOptions.SetBitmapScalingMode(thumb, BitmapScalingMode.Linear);
        visual.Children.Add(thumb);

        durationText = new TextBlock { FontSize = 9.5, Foreground = Brushes.White, FontWeight = FontWeights.Medium };
        durationPill = new Border
        {
            Background = BadgeScrim, CornerRadius = new CornerRadius(3),
            Padding = new Thickness(3, 1, 3, 1), Margin = new Thickness(0, 0, 3, 3),
            HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom,
            Visibility = Visibility.Collapsed, Child = durationText
        };
        visual.Children.Add(durationPill);
        DockPanel.SetDock(visual, Dock.Left);
        dock.Children.Add(visual);

        heartOutline = host.Glyph("heart", host.MutedInkBrush, 16, 1.7);
        heartFilled = host.Glyph("heartfill", host.AccentBrush, 16, 1.7);
        var heartGrid = new Grid();
        heartGrid.Children.Add(heartOutline);
        heartGrid.Children.Add(heartFilled);
        heartBtn = new Border
        {
            Width = 34, Height = 34, CornerRadius = new CornerRadius(8),
            Background = Brushes.Transparent, VerticalAlignment = VerticalAlignment.Center,
            Cursor = Cursors.Hand, ToolTip = I18n.T("Favorites"), Child = heartGrid
        };
        heartBtn.MouseLeftButtonUp += (_, e) =>
        {
            e.Handled = true;
            if (boundItem is Entry item) host.ToggleFavoriteFromTile(item, this);
        };
        DockPanel.SetDock(heartBtn, Dock.Right);
        dock.Children.Add(heartBtn);

        var labels = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        titleText = new TextBlock
        {
            FontSize = 13, FontWeight = FontWeights.Medium, Foreground = host.InkBrush,
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        detailText = new TextBlock
        {
            FontSize = 11, Foreground = host.MutedInkBrush,
            TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 2, 0, 0)
        };
        labels.Children.Add(titleText);
        labels.Children.Add(detailText);
        dock.Children.Add(labels);

        MouseEnter += (_, _) => { hovered = true; UpdateVisualState(); };
        MouseLeave += (_, _) => { hovered = false; UpdateVisualState(); };
        MouseLeftButtonUp += (_, e) =>
        {
            if (e.Handled || boundItem is not Entry item) return;
            e.Handled = true;
            if ((Keyboard.Modifiers & ModifierKeys.Control) != 0) host.ToggleTileSelection(item);
            else _ = host.OpenFromTile(item);
        };
        ContextMenu = new ContextMenu();
        ContextMenuOpening += (_, e) =>
        {
            if (boundItem is not Entry item) { e.Handled = true; return; }
            e.Handled = true;
            var menu = host.BuildTileContextMenu(item);
            menu.PlacementTarget = this;
            menu.IsOpen = true;
        };
    }

    public void Bind(Entry item)
    {
        bool sameItem = boundItem?.Location == item.Location;
        if (!sameItem)
        {
            host.UnregisterTile(this);
            thumbCts?.Cancel();
            thumbCts = null;
            boundItem = item;
            host.RegisterTile(this);
        }

        ToolTip = item.Name;
        titleText.Text = host.TileTitle(item);
        detailText.Text = host.TileDetail(item);
        fallbackMusic.Visibility = item.Kind == "Music" ? Visibility.Visible : Visibility.Collapsed;
        fallbackPhoto.Visibility = item.Kind == "Photos" ? Visibility.Visible : Visibility.Collapsed;
        fallbackVideo.Visibility = item.Kind is not ("Music" or "Photos") ? Visibility.Visible : Visibility.Collapsed;

        UpdateVisualState();

        if (MediaThumbnail.TryCached(item, out var cached))
        {
            thumb.Source = cached.image;
            ApplyDuration(cached.duration);
            if (cached.image == null && item.Kind == "Music") LoadAsync(item, onlySongArt: true);
        }
        else if (!sameItem || thumb.Source == null)
        {
            thumb.Source = null;
            durationPill.Visibility = Visibility.Collapsed;
            LoadAsync(item, onlySongArt: false);
        }
    }

    async void LoadAsync(Entry item, bool onlySongArt)
    {
        thumbCts?.Cancel();
        var cts = new CancellationTokenSource();
        thumbCts = cts;
        var token = cts.Token;
        try
        {
            if (!onlySongArt)
            {
                await host.WaitLibraryScrollIdle(token);
                var result = await MediaThumbnail.Get(item);
                if (token.IsCancellationRequested || boundItem?.Location != item.Location) return;
                if (result.image != null) thumb.Source = result.image;
                ApplyDuration(result.duration);
                if (result.image != null) return;
            }
            if (item.Kind == "Music")
            {
                var art = await Task.Run(() => SongArtwork.Load(item.Location), token);
                if (!token.IsCancellationRequested && boundItem?.Location == item.Location && art != null)
                    thumb.Source = art;
            }
        }
        catch (OperationCanceledException) { }
        catch { } finally { if (ReferenceEquals(thumbCts, cts)) thumbCts = null; cts.Dispose(); }
    }

    void ApplyDuration(double seconds)
    {
        if (seconds > 0)
        {
            durationText.Text = MainWindow.FormatMediaTime((long)(seconds * 1000));
            durationPill.Visibility = Visibility.Visible;
        }
        else durationPill.Visibility = Visibility.Collapsed;
    }

    public void RefreshSelection() => UpdateVisualState();

    public void RefreshSongMetadata(string title, BitmapSource? art)
    {
        titleText.Text = title;
        if (art != null) thumb.Source = art;
    }

    internal void UpdateVisualState()
    {
        if (boundItem is not Entry item) return;
        bool selected = host.IsTileSelected(item);
        bool favorite = host.IsTileFavorite(item);
        Background = selected ? host.SelectionAccentBrush : (hovered ? host.HoverPillBrush : Brushes.Transparent);
        BorderBrush = selected ? host.CardHoverBorderBrush : Brushes.Transparent;
        heartBtn.Visibility = (hovered || favorite) ? Visibility.Visible : Visibility.Hidden;
        heartFilled.Visibility = favorite ? Visibility.Visible : Visibility.Collapsed;
        heartOutline.Visibility = favorite ? Visibility.Collapsed : Visibility.Visible;
    }

    public void Detach()
    {
        thumbCts?.Cancel();
        thumbCts = null;
        host.UnregisterTile(this);
        boundItem = null;
        hovered = false;
    }
}
