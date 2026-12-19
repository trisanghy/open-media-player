using System;
using System.Linq;
using System.IO;
using System.Collections.Generic;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Input;
using System.Windows.Shell;

namespace OpenMediaPlayer;

sealed partial class MainWindow
{
    static string RunningBuild => Assembly.GetExecutingAssembly()
        .GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
        ?? Assembly.GetExecutingAssembly().GetName().Version?.ToString() ?? "Unknown";
    static string RunningVersion => RunningBuild.Split('+')[0];
    static string L(string en, string vi) => I18n.Language == "vi" ? vi : I18n.T(en);

    void Settings() => ShowMacStyleSettings();
    void ShowGestureGuide() => ShowMacStyleSettings("gestures");
    void ShowKeyboardShortcuts() => ShowMacStyleSettings("shortcuts");

    void ShowMacStyleSettings(string initial = "general")
    {
        var win = new Window
        {
            Title = L("Settings", "Cài đặt"), Owner = this, Width = Math.Min(880, SystemParameters.WorkArea.Width - 24),
            Height = Math.Min(650, SystemParameters.WorkArea.Height - 36), MinWidth = 540, MinHeight = 360,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = surface, Foreground = ink,
            FontFamily = new FontFamily("Segoe UI"), FontSize = 13, ShowInTaskbar = false
        };
        var root = new Grid { Background = surface };
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(44) });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(55) });
        win.Content = root;
        // Client-drawn title bar matches the active theme even on Windows 10.
        win.WindowStyle = WindowStyle.None;
        WindowChrome.SetWindowChrome(win, new WindowChrome { CaptionHeight = 44, ResizeBorderThickness = new Thickness(6), GlassFrameThickness = new Thickness(0), CornerRadius = new CornerRadius(0), UseAeroCaptionButtons = false });
        var titleBar = new Grid { Background = panel };
        titleBar.Children.Add(new TextBlock { Text = L("Settings", "Cài đặt") + " · Open Media Player", FontSize = 14, FontWeight = FontWeights.SemiBold, Margin = new Thickness(17, 0, 55, 0), VerticalAlignment = VerticalAlignment.Center, Foreground = ink });
        var close = B("×", () => win.Close()); close.Width = 38; close.Height = 30; close.MinHeight = 30; close.FontSize = 19; close.Padding = new Thickness(0); close.HorizontalAlignment = HorizontalAlignment.Right; close.VerticalAlignment = VerticalAlignment.Center; close.Margin = new Thickness(0, 0, 8, 0); close.ToolTip = L("Close", "Đóng");
        WindowChrome.SetIsHitTestVisibleInChrome(close, true); titleBar.Children.Add(close); root.Children.Add(titleBar);
        var layout = new Grid();
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(205) });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(layout, 1); root.Children.Add(layout);
        var side = new StackPanel { Margin = new Thickness(10, 12, 10, 12) };
        var sidebar = new ScrollViewer { Background = sidebarFill, Content = side, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        layout.Children.Add(sidebar);
        var right = new DockPanel { Margin = new Thickness(22, 17, 21, 14) };
        Grid.SetColumn(right, 1); layout.Children.Add(right);
        var pageTitle = new TextBlock { FontSize = 24, FontWeight = FontWeights.SemiBold, Foreground = ink, Margin = new Thickness(0, 0, 0, 12) };
        DockPanel.SetDock(pageTitle, Dock.Top); right.Children.Add(pageTitle);
        var body = new StackPanel();
        var scroll = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        right.Children.Add(scroll);
        var footer = new DockPanel { Background = panel, LastChildFill = true, Margin = new Thickness(0), };
        Grid.SetRow(footer, 2); root.Children.Add(footer);
        var done = B("Done", () => win.Close()); done.Content = L("Done", "Xong"); done.Background = accent; done.Foreground = accentInk; done.MinWidth = 90; done.Margin = new Thickness(6, 8, 16, 8); win.PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; win.Close(); } }; DockPanel.SetDock(done, Dock.Right); footer.Children.Add(done);
        var version = new TextBlock { Text = "Open Media Player · " + RunningVersion + " · Lab / x64", ToolTip = RunningBuild, VerticalAlignment = VerticalAlignment.Center, Foreground = mutedInk, Margin = new Thickness(14, 0, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis };
        footer.Children.Add(version);

        var pages = new (string Id, string Name, string Symbol)[] {
            ("general", L("General","Chung"), "⚙"), ("appearance", L("Appearance","Giao diện"), "◐"),
            ("playback", L("Playback","Phát nội dung"), "▶"), ("shortcuts", L("Keyboard shortcuts","Phím tắt"), "⌨"),
            ("gestures", L("Gesture guide","Thao tác cử chỉ"), "⇆"), ("slideshow", L("Slideshow","Trình chiếu"), "▧"),
            ("metadata", L("Artwork & lyrics","Ảnh bìa và lời nhạc"), "♫"), ("subtitles", L("Subtitles","Phụ đề"), "CC"),
            ("updates", L("Updates","Cập nhật"), "↻"), ("debug", L("Debug","Gỡ lỗi"), "⚒"),
            ("credits", L("Credits & Discover apps","Giới thiệu"), "ⓘ")
        };
        var buttons = new Dictionary<string, Button>();
        StackPanel? card = null;
        void Group(string label)
        {
            if (!string.IsNullOrEmpty(label)) body.Children.Add(new TextBlock { Text = label, Foreground = mutedInk, FontWeight = FontWeights.SemiBold, FontSize = 12, Margin = new Thickness(2, body.Children.Count == 0 ? 0 : 14, 0, 6) });
            card = new StackPanel();
            body.Children.Add(new Border { Background = panel, BorderBrush = outline, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(12), Padding = new Thickness(13, 4, 13, 4), Child = card });
        }
        void Add(UIElement element)
        {
            if (card == null) Group("");
            if (card!.Children.Count > 0) card.Children.Add(new Border { Height = 1, Background = outline, Opacity = .55 });
            card.Children.Add(element);
        }
        StackPanel Label(string title, string detail = "")
        {
            var p = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            p.Children.Add(new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap, Foreground = ink, FontSize = 13 });
            if (detail.Length > 0) p.Children.Add(new TextBlock { Text = detail, TextWrapping = TextWrapping.Wrap, Foreground = mutedInk, FontSize = 11.5, Margin = new Thickness(0, 3, 0, 0) });
            return p;
        }
        void Row(string title, UIElement control, string detail = "")
        {
            var g = new Grid { Margin = new Thickness(0, 9, 0, 9), MinHeight = 26 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var label = Label(title, detail); label.Margin = new Thickness(0, 0, 12, 0); g.Children.Add(label);
            Grid.SetColumn(control, 1); g.Children.Add(control); Add(g);
        }
        void Note(string title, string detail) { var p = Label(title, detail); p.Margin = new Thickness(0, 9, 0, 9); Add(p); }
        void Switch(string title, bool value, Action<bool> set, string detail = "", bool enabled = true)
        {
            var toggle = new CheckBox { IsChecked = value, IsEnabled = enabled, VerticalAlignment = VerticalAlignment.Center, ToolTip = title, Focusable = true };
            PopupTheme.StyleSwitch(toggle, accent, buttonFill, ink);
            System.Windows.Automation.AutomationProperties.SetName(toggle, title);
            toggle.Checked += (_, _) => { set(true); prefs.Save(); };
            toggle.Unchecked += (_, _) => { set(false); prefs.Save(); };
            Row(title, toggle, detail);
        }
        void ActionRow(string title, string caption, Action action, string detail = "")
        {
            var b = B(caption, action); b.Content = caption; b.MinWidth = 90; b.Margin = new Thickness(0); Row(title, b, detail);
        }
        void SelectRow(string title, IEnumerable<KeyValuePair<string,string>> options, string value, Action<string> set, string detail = "")
        {
            var combo = new ComboBox { Width = 150, MinHeight = 31, ItemsSource = options.ToArray(), DisplayMemberPath = "Value", SelectedValuePath = "Key", SelectedValue = value, Foreground = ink, Background = surface, BorderBrush = outline };
            PopupTheme.StyleCombo(combo, surface, ink, outline, selectionAccent);
            combo.SelectionChanged += (_, _) => { if (combo.SelectedValue is string v) { set(v); prefs.Save(); } };
            Row(title, combo, detail);
        }
        void SliderRow(string title, double value, double min, double max, double step, Action<double> set, Func<double,string> label)
        {
            var slider = new Slider { Minimum = min, Maximum = max, TickFrequency = step, IsSnapToTickEnabled = true, Width = 132, Value = Math.Clamp(value, min, max) };
            StyleMacSlider(slider);
            var valueText = new TextBlock { Text = label(slider.Value), FontSize = 11, Foreground = mutedInk, HorizontalAlignment = HorizontalAlignment.Right };
            var stack = new StackPanel { Children = { valueText, slider } };
            slider.ValueChanged += (_, _) => { valueText.Text = label(slider.Value); set(slider.Value); prefs.Save(); };
            Row(title, stack);
        }
        void Secret(string title, string value, Action<string> set)
        {
            var box = new PasswordBox { Password = value, Width = 150, MinHeight = 30, Padding = new Thickness(6), Background = surface, Foreground = ink, BorderBrush = outline };
            box.PasswordChanged += (_, _) => set(box.Password); Row(title, box);
        }
        KeyValuePair<string,string> Opt(string key, string name) => new(key, name);
        void Page(string id)
        {
            body.Children.Clear(); card = null; scroll.ScrollToTop();
            pageTitle.Text = pages.First(x => x.Id == id).Name;
            foreach (var pair in buttons) pair.Value.Background = pair.Key == id ? selectionAccent : Brushes.Transparent;
            switch (id)
            {
                case "general":
                    Group(L("Interface", "Giao diện"));
                    ActionRow(I18n.T("Interface language"), I18n.T("Interface language"), ChooseLanguage, I18n.Languages.TryGetValue(I18n.Language, out var lang) ? lang : I18n.Language);
                    Switch(I18n.T("Always on top"), prefs.AlwaysOnTop, v => { prefs.AlwaysOnTop = v; Topmost = v; });
                    Group(L("Library", "Thư viện"));
                    Switch(I18n.T("Auto-refresh library every minute"), prefs.AutoRefresh, v => prefs.AutoRefresh = v);
                    Switch(I18n.T("Show recommendations button"), prefs.ShowRecommendations, v => { prefs.ShowRecommendations = v; if (recommendationControl != null) recommendationControl.Visibility = v ? Visibility.Visible : Visibility.Collapsed; }, I18n.T("Local Bayesian model. History and preferences stay on this device; no data is shared."));
                    Group(L("System", "Hệ thống"));
                    ActionRow(I18n.T("Make default media player…"), L("Set default","Đặt mặc định"), AskDefault);
                    ActionRow(I18n.T("Remove startup video"), L("Remove","Bỏ"), () => { prefs.StartupVideo = null; prefs.Save(); });
                    break;
                case "appearance":
                    Group(L("Theme and effects","Chủ đề và hiệu ứng"));
                    SelectRow(I18n.T("Theme"), new[]{"Graphite Purple","Midnight Blue","Pure Black","Light Minimal","Forest Green"}.Select(x => Opt(x,I18n.T(x))), prefs.Theme, v => { prefs.Theme = v; ApplyTheme(); Render(); PopupTheme.Apply(win); WindowChromeTheme.Apply(win); });
                    Switch(I18n.T("Disable all effects"), prefs.DisableEffects, v => prefs.DisableEffects = v);
                    Group(I18n.T("Playback control size"));
                    void Size(string key, bool full, bool height) => SliderRow(I18n.T(key), height ? TransportHeightPreference(full) : TransportButtonPreference(full), height ? .9 : .7, 2, .05, v => { if(height){if(full)prefs.FullscreenTransportHeightScale=v;else prefs.WindowTransportHeightScale=v;}else{if(full)prefs.FullscreenTransportButtonScale=v;else prefs.WindowTransportButtonScale=v;} QueueTransportScale(); }, v => Math.Round(v*100)+"%");
                    Size("Windowed player buttons", false, false); Size("Windowed control bar height", false, true); Size("Fullscreen player buttons", true, false); Size("Fullscreen control bar height", true, true);
                    ActionRow(I18n.T("Reset defaults"), L("Reset","Khôi phục"), () => { prefs.WindowTransportButtonScale = prefs.WindowTransportHeightScale = prefs.FullscreenTransportButtonScale = prefs.FullscreenTransportHeightScale = 1; prefs.Save(); QueueTransportScale(); Page(id); });
                    Group(L("Library layout","Bố cục thư viện"));
                    SliderRow(L("Thumbnail size","Kích thước ảnh thu nhỏ"), prefs.LibraryCardDensity, 110, 250, 20, v => { prefs.LibraryCardDensity = v; Render(); }, v => v.ToString("0")+" px");
                    break;
                case "playback":
                    Group(L("Resume playback","Tiếp tục phát"));
                    Switch(I18n.T("Show last media on startup"), prefs.ReopenLastFile, v => prefs.ReopenLastFile = v);
                    Switch(I18n.T("Resume last playback position"), prefs.RestoreLastPosition, v => prefs.RestoreLastPosition = v);
                    Switch(I18n.T("Play automatically on reopening"), prefs.AutoplayRestoredFile, v => prefs.AutoplayRestoredFile = v);
                    Switch(I18n.T("Resume unfinished videos"), prefs.ResumeUnfinishedVideos, v => prefs.ResumeUnfinishedVideos = v, I18n.T("When opening a video again, continue from its saved position instead of the beginning."));
                    Group(L("Controls and windows","Điều khiển và cửa sổ"));
                    Switch(I18n.T("Show quick playback controls"), prefs.QuickControls, v => { prefs.QuickControls = v; ConfigureQuickControls(); });
                    Switch(L("Combine quick controls","Gộp điều khiển nhanh"), prefs.CombinedQuickControls, v => { prefs.CombinedQuickControls = v; ConfigureQuickControls(); }, L("Single click: play/pause · double: next · triple: previous", "Một lần: phát/tạm dừng · hai lần: tiếp · ba lần: trước"));
                    Switch(I18n.T("Auto picture in picture"), prefs.AutoPiP, v => prefs.AutoPiP = v);
                    Switch(L("Keep display awake for video","Giữ màn hình sáng khi xem video"), prefs.KeepDisplayAwake, v => prefs.KeepDisplayAwake = v);
                    Switch(L("Keep display awake for music","Giữ màn hình sáng khi nghe nhạc"), prefs.KeepDisplayAwakeForMusic, v => prefs.KeepDisplayAwakeForMusic = v);
                    break;
                case "gestures":
                    Group(L("Gesture controls","Điều khiển cử chỉ"));
                    Switch(I18n.T("Trackpad gestures"), prefs.MediaGestures, v => { prefs.MediaGestures = v; CancelSwipe(); });
                    Switch(I18n.T("Two-finger swipe to change media"), prefs.HorizontalSwipe, v => { prefs.HorizontalSwipe = v; CancelSwipe(); });
                    Group(L("Media · music, video, photos","Nội dung · nhạc, video, ảnh"));
                    Note("↕  " + L("Swipe up / down","Vuốt lên / xuống"), L("Enter fullscreen; leave fullscreen or return to the library. Touch or Precision Touchpad events depend on the device driver.","Vào toàn màn hình; thoát toàn màn hình hoặc về thư viện. Sự kiện cảm ứng / touchpad phụ thuộc trình điều khiển thiết bị."));
                    Note("↔  " + L("Swipe left / right","Vuốt trái / phải"), L("Previous / next media with a following preview; horizontal wheel is supported.","Chuyển nội dung trước / sau với hiệu ứng xem trước; hỗ trợ cuộn ngang."));
                    Note("⊕  " + L("Pinch / Ctrl + wheel","Chụm ngón / Ctrl + cuộn"), L("Zoom photos around the pointer, or zoom video around its center.","Thu phóng ảnh tại con trỏ, hoặc thu phóng video ở tâm."));
                    Note("✥  " + L("Pan and swipe at edge","Kéo ảnh và vuốt qua mép"), L("Move a zoomed photo; horizontal overflow can switch media.","Di chuyển ảnh đang phóng; vuốt quá mép ngang để chuyển nội dung."));
                    Note("↻  " + L("Rotate","Xoay"), L("Two-finger rotation on photos, with angle snapping.","Xoay ảnh bằng hai ngón, có tự bắt góc."));
                    Note("↖  " + L("Mouse gestures","Cử chỉ chuột"), L("Wheel zooms media, drag pans photos, double-click toggles fullscreen for photos and video, single-click video toggles playback. Press 0 to reset.","Cuộn để thu phóng, kéo ảnh để di chuyển, nhấp đúp ảnh/video để toàn màn hình, nhấp một lần video để phát/dừng. Phím 0 đặt lại."));
                    Group(L("Library and picture in picture","Thư viện và cửa sổ nổi"));
                    Note("⊞  " + L("Library density","Mật độ thư viện"), L("Ctrl + wheel or pinch on the grid changes thumbnail density; ordinary scrolling and right-click menus remain available.","Ctrl + cuộn hoặc chụm ngón trên lưới để đổi mật độ ảnh; vẫn cuộn và mở menu chuột phải bình thường."));
                    Note("▣  " + L("Picture in picture","Cửa sổ nổi"), L("Pinch or Ctrl + wheel to resize, drag to move, double-click to close.","Chụm ngón hoặc Ctrl + cuộn để đổi kích thước, kéo để di chuyển, nhấp đúp để đóng."));
                    Note(L("Windows input limitations","Giới hạn thao tác trên Windows"), L("Video free panning and rotation are not yet supported by the current VLC viewport. Some touchpads reserve multi-finger gestures for Windows.","Khung VLC hiện chưa hỗ trợ kéo tự do và xoay video. Một số touchpad giữ riêng cử chỉ nhiều ngón cho Windows."));
                    break;
                case "shortcuts":
                    Group(L("Playback and navigation","Phát và điều hướng"));
                    foreach (var item in new[]{
                        ("Space",L("Play / pause or slideshow","Phát / tạm dừng hoặc trình chiếu")),("← / →",L("Seek ±5 seconds; previous/next photo","Tua ±5 giây; ảnh trước/sau")),("↑ / ↓",L("Volume in fullscreen video; navigate library","Âm lượng video toàn màn hình; điều hướng thư viện")),("F",I18n.T("Fullscreen")),("Esc",L("Exit fullscreen / return to library","Thoát toàn màn hình / về thư viện")),("0",L("Reset photo/video view","Đặt lại khung ảnh/video")),("Alt + ← / →",L("Previous / next section","Mục trước / sau")),("Ctrl + O",L("Open media","Mở nội dung")),("Enter",L("Open selection / toggle playback","Mở mục đã chọn / phát dừng")) })
                        Row(item.Item2, new TextBlock { Text = item.Item1, Foreground = accent, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center });
                    break;
                case "slideshow":
                    Group(L("Playback","Phát trình chiếu"));
                    Switch(I18n.T("Start slideshow on launch"), prefs.SlideshowAutoStart, v => prefs.SlideshowAutoStart = v);
                    Switch(I18n.T("Fullscreen"), prefs.SlideshowFullscreen, v => prefs.SlideshowFullscreen = v);
                    Switch(I18n.T("Loop slideshow"), prefs.SlideshowLoop, v => prefs.SlideshowLoop = v);
                    Switch(I18n.T("Shuffle"), prefs.SlideshowShuffle, v => prefs.SlideshowShuffle = v);
                    SliderRow(L("Slide duration","Thời gian mỗi ảnh"), prefs.SlideshowSeconds, 1, 30, 1, v => { prefs.SlideshowSeconds = v; slideshowTimer.Interval = TimeSpan.FromSeconds(v); }, v => v.ToString("0")+" s");
                    SelectRow(L("Transition","Chuyển cảnh"), new[]{Opt("none",I18n.T("None")),Opt("fade",I18n.T("Fade"))}, prefs.SlideshowEffect == "none" ? "none" : "fade", v => prefs.SlideshowEffect = v);
                    ActionRow(L("Start slideshow","Bắt đầu trình chiếu"), L("Start","Bắt đầu"), () => { if(currentMode=="photo"){win.Close(); if(prefs.SlideshowFullscreen&&!photoFocus)EnterPhotoFullscreen(); StartSlideshow();} }, L("Open a photo first.","Hãy mở một ảnh trước."));
                    break;
                case "metadata":
                    Group(L("Artwork & lyrics","Ảnh bìa và lời nhạc"));
                    Switch(I18n.T("Automatically look up metadata online (opt-in)"), prefs.Online, v => { prefs.Online = v; enrichment?.Cancel(); if(v&&current!=null)_=Enrich(current); });
                    Switch(I18n.T("Save music tags into files"), prefs.EmbedMusicMetadata, v => prefs.EmbedMusicMetadata = v, I18n.T("When idle, add missing artwork, song information and lyrics to supported local music files without re-encoding audio."));
                    Switch(L("Click lyrics to seek","Nhấp lời nhạc để tua"), prefs.LyricSeek, v => prefs.LyricSeek = v);
                    Secret(I18n.T("TMDB read access token"), tmdb, s => tmdb = s);
                    Note(L("Provider privacy","Riêng tư nhà cung cấp"), I18n.T("Only media metadata is sent to providers. Keys remain in memory. Uses TMDB API; not endorsed by TMDB."));
                    break;
                case "subtitles":
                    Group(L("Subtitles","Phụ đề"));
                    ActionRow(I18n.T("Subtitle style"), L("Customize","Tùy chỉnh"), SubtitleStyle);
                    SelectRow(L("Search language","Ngôn ngữ tìm kiếm"), new[]{"vi","en","zh-cn","ja","ko","th","fr","de","es","ru","id","ms"}.Select(x=>Opt(x,I18n.Languages.TryGetValue(x,out var n)?n:x)), prefs.Language, v => prefs.Language=v);
                    Secret(I18n.T("OpenSubtitles API key"), subKey, s => subKey=s);
                    Secret(I18n.T("OpenSubtitles access token"), subToken, s => subToken=s);
                    Note(L("Online search","Tìm trực tuyến"), L("Enable online metadata in Artwork & lyrics to search providers. Keys remain in memory.","Bật tra cứu trực tuyến ở Ảnh bìa và lời nhạc để tìm từ nhà cung cấp. Khóa chỉ lưu trong bộ nhớ."));
                    break;
                case "updates":
                    Group(L("Installed application","Ứng dụng đã cài"));
                    Note(I18n.T("Current version"), RunningVersion);
                    Note(L("Build","Bản dựng"), RunningBuild);
                    Note(L("Channel","Kênh"), "Lab · Windows x64");
                    ActionRow(L("Lab builds","Bản dựng Lab"), L("Check releases","Xem bản phát hành"), () => { try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("https://github.com/trisanghy/open-media-player/releases?q=lab-v"){UseShellExecute=true}); } catch(Exception ex){status.Text=ex.Message;} });
                    ActionRow(L("Verified CI previews","Bản CI đã xác minh"), L("Choose version","Chọn phiên bản"), ShowVersionPicker);
                    break;
                case "debug":
                    Group(L("Diagnostics","Chẩn đoán"));
                    Switch(L("Enable debug logging","Bật ghi nhật ký gỡ lỗi"), prefs.DebugEnabled, v => prefs.DebugEnabled=v);
                    ActionRow(L("Debug log","Nhật ký gỡ lỗi"), L("Open log","Mở nhật ký"), ShowDebug, RunningBuild);
                    break;
                case "credits":
                    Group(L("About Open Media Player","Về Open Media Player"));
                    Note("Open Media Player · " + RunningVersion, "Lab · Windows x64 · GPL-3.0");
                    Add(TrisanghyCredits());
                    break;
            }
            PopupTheme.Apply(win);
        }
        foreach (var item in pages)
        {
            var id = item.Id;
            var btn = B(item.Symbol + "  " + item.Name, () => Page(id));
            btn.Content = item.Symbol + "  " + item.Name; btn.HorizontalContentAlignment = HorizontalAlignment.Left; btn.Padding = new Thickness(11, 7, 6, 7); btn.Margin = new Thickness(0, 2, 0, 2); btn.MinHeight = 36; buttons[id] = btn; side.Children.Add(btn);
        }
        Page(buttons.ContainsKey(initial) ? initial : "general");
        Exception? captureError = null;
        if (Environment.GetEnvironmentVariable("CI") == "true" && themeAuditDialogPath is string capturePath)
        {
            win.ContentRendered += (_, _) =>
            {
                try
                {
                    CaptureAuditDialog(win, root, capturePath);
                    if (prefs.Theme == "Graphite Purple")
                    {
                        foreach (var page in pages.Where(p => p.Id != "general"))
                        {
                            Page(page.Id); win.UpdateLayout();
                            CaptureAuditDialog(win, root, Path.Combine(Path.GetDirectoryName(capturePath)!, Path.GetFileNameWithoutExtension(capturePath) + "-" + page.Id + ".png"));
                        }
                    }
                }
                catch(Exception ex) { captureError = ex; }
                finally { win.Close(); }
            };
        }
        win.ShowDialog();
        if(captureError != null) throw new Exception("Settings visual capture failed", captureError);
    }
}
