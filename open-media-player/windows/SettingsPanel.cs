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
using System.Windows.Shapes;
using System.Windows.Threading;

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
            Title = L("Settings", "Cài đặt"), Owner = this, Width = Math.Min(800, SystemParameters.WorkArea.Width - 24),
            Height = Math.Min(560, SystemParameters.WorkArea.Height - 36), MinWidth = 540, MinHeight = 360,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, Background = surface, Foreground = ink,
            FontFamily = new FontFamily("Segoe UI"), FontSize = 13, ShowInTaskbar = false
        };
        var root = new Grid { Background = surface };
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(60) });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(28) });
        win.Content = root;
        // Client-drawn title bar matches the active theme even on Windows 10.
        win.WindowStyle = WindowStyle.None;
        WindowChrome.SetWindowChrome(win, new WindowChrome { CaptionHeight = 60, ResizeBorderThickness = new Thickness(6), GlassFrameThickness = new Thickness(0), CornerRadius = new CornerRadius(0), UseAeroCaptionButtons = false });
        var titleBar = new Grid { Background = surface };
        var titleLabel = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(17,0,100,0), VerticalAlignment = VerticalAlignment.Center }; titleLabel.Children.Add(Glyph("settings",accent,20)); titleLabel.Children.Add(new TextBlock { Text = L("Settings", "Cài đặt"), FontSize = 18, FontWeight = FontWeights.SemiBold, Margin = new Thickness(10, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, Foreground = ink }); titleBar.Children.Add(titleLabel);
        var close = B("Done", () => win.Close()); close.Content = L("Done","Xong"); close.Width = 74; close.Height = 32; close.MinHeight = 32; close.Background = accent; close.Foreground = accentInk; close.FontSize = 13; close.Padding = new Thickness(5,0,5,0); close.HorizontalAlignment = HorizontalAlignment.Right; close.VerticalAlignment = VerticalAlignment.Center; close.Margin = new Thickness(0, 0, 17, 0); close.ToolTip = L("Close", "Đóng");
        WindowChrome.SetIsHitTestVisibleInChrome(close, true); titleBar.Children.Add(close); root.Children.Add(titleBar);
        var separator = new Border { Background=outline, Height=1, VerticalAlignment=VerticalAlignment.Bottom }; titleBar.Children.Add(separator);
        var layout = new Grid();
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(205) });
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(layout, 1); root.Children.Add(layout);
        var side = new StackPanel { Margin = new Thickness(10, 12, 10, 12) };
        var sidebar = new ScrollViewer { Background = sidebarFill, Content = side, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        SmoothScrollBehavior.Attach(sidebar, () => EffectsEnabled);
        layout.Children.Add(sidebar);
        var sideLine = new Border { Width=1, HorizontalAlignment=HorizontalAlignment.Right, Background=outline, Opacity=.45 }; layout.Children.Add(sideLine);
        var right = new DockPanel { Margin = new Thickness(24, 18, 22, 14) };
        Grid.SetColumn(right, 1); layout.Children.Add(right);
        var pageTitle = new TextBlock { FontSize = 19, FontWeight = FontWeights.SemiBold, Foreground = ink, Margin = new Thickness(0, 0, 0, 12) };
        DockPanel.SetDock(pageTitle, Dock.Top); right.Children.Add(pageTitle);
        var body = new StackPanel();
        var scroll = new ScrollViewer { Content = body, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        var bodyScroll = SmoothScrollBehavior.Attach(scroll, () => EffectsEnabled);
        right.Children.Add(scroll);
        var footer = new DockPanel { Background = surface, LastChildFill = true, Margin = new Thickness(0), };
        Grid.SetRow(footer, 2); root.Children.Add(footer);
        win.PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) { e.Handled = true; win.Close(); } };
        var version = new TextBlock { Text = "Open Media Player · " + RunningVersion + " · Lab / x64", ToolTip = RunningBuild, VerticalAlignment = VerticalAlignment.Center, Foreground = mutedInk, FontSize = 11.5, Margin = new Thickness(14, 0, 0, 0), TextTrimming = TextTrimming.CharacterEllipsis };
        footer.Children.Add(version);

        var pages = new (string Id, string Name, string GlyphName)[] {
            ("general", L("General","Chung"), "general"), ("appearance", L("Appearance","Giao diện"), "appearance"),
            ("playback", L("Playback","Phát nội dung"), "playbox"), ("shortcuts", L("Keyboard shortcuts","Phím tắt"), "keyboard"),
            ("gestures", L("Gesture guide","Hướng dẫn thao tác"), "gesture"), ("slideshow", L("Slideshow","Trình chiếu"), "slideshow"),
            ("metadata", L("Artwork & lyrics","Ảnh bìa và lời nhạc"), "music"), ("subtitles", L("Subtitles","Phụ đề"), "cc"),
            ("updates", L("Updates","Cập nhật"), "updates"), ("debug", L("Debug","Gỡ lỗi"), "debug"),
            ("credits", L("Credits & Discover apps","Credits & Discovery"), "info")
        };
        var buttons = new Dictionary<string, (Button Button, TextBlock Text, string GlyphName, Border IconSlot)>();
        StackPanel? card = null;
        void Group(string label)
        {
            if (!string.IsNullOrEmpty(label)) body.Children.Add(new TextBlock { Text = label, Foreground = mutedInk, FontWeight = FontWeights.SemiBold, FontSize = 12, Margin = new Thickness(2, body.Children.Count == 0 ? 0 : 14, 0, 6) });
            card = new StackPanel();
            body.Children.Add(new Border { Background = panel, BorderBrush = outline, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(12), Padding = new Thickness(14, 4, 14, 4), Child = card });
        }
        void Add(UIElement element)
        {
            if (card == null) Group("");
            if (card!.Children.Count > 0) card.Children.Add(new Border { Height = 1, Background = outline, Opacity = .38 });
            card.Children.Add(element);
        }
        StackPanel Label(string title, string detail = "")
        {
            var p = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            p.Children.Add(new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap, Foreground = ink, FontSize = 13, FontWeight = FontWeights.Medium });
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
        void Note(string title, string detail) { var p = Label(title, detail); p.Margin = new Thickness(0, 9, 0, 9); Add(p); } var sliderSaveTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) }; sliderSaveTimer.Tick += (_, _) => { sliderSaveTimer.Stop(); prefs.Save(); }; win.Closed += (_, _) => { if (sliderSaveTimer.IsEnabled) { sliderSaveTimer.Stop(); prefs.Save(); } }; UIElement GestureIcon(string data) { var path = new System.Windows.Shapes.Path { Data = Geometry.Parse(data), Stroke = ink, StrokeThickness = 1.8, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round, StrokeLineJoin = PenLineJoin.Round, SnapsToDevicePixels = true }; var canvas = new Canvas { Width = 24, Height = 24, SnapsToDevicePixels = true, UseLayoutRounding = true }; canvas.Children.Add(path); return new Viewbox { Width = 18, Height = 18, Stretch = Stretch.Uniform, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0), SnapsToDevicePixels = true, UseLayoutRounding = true, Child = canvas }; } void GestureNote(string iconData, string title, string detail) { var row = new Grid { Margin = new Thickness(0, 9, 0, 9), SnapsToDevicePixels = true, UseLayoutRounding = true }; row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto }); row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) }); row.Children.Add(GestureIcon(iconData)); var p = Label(title, detail); Grid.SetColumn(p, 1); row.Children.Add(p); Add(row); }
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
            var slider = new Slider { Minimum = min, Maximum = max, TickFrequency = step, IsSnapToTickEnabled = true, HorizontalAlignment=HorizontalAlignment.Stretch, Value = Math.Clamp(value, min, max) };
            StyleMacSlider(slider);
            var valueText = new TextBlock { Text = label(slider.Value), FontSize = 11, Foreground = mutedInk, HorizontalAlignment = HorizontalAlignment.Right };
            var heading = new DockPanel { LastChildFill = true }; DockPanel.SetDock(valueText,Dock.Right); heading.Children.Add(valueText); heading.Children.Add(Label(title));
            var stack = new StackPanel { Margin=new Thickness(0,10,0,8), Children = { heading, slider } };
            slider.ValueChanged += (_, _) => { valueText.Text = label(slider.Value); set(slider.Value); sliderSaveTimer.Stop(); sliderSaveTimer.Start(); };
            Add(stack);
        }
        void Secret(string title, string value, Action<string> set)
        {
            var box = new PasswordBox { Password = value, Width = 150, MinHeight = 30, Padding = new Thickness(6), Background = surface, Foreground = ink, BorderBrush = outline };
            box.PasswordChanged += (_, _) => set(box.Password); Row(title, box);
        }
        KeyValuePair<string,string> Opt(string key, string name) => new(key, name);
        string gestureCategory = "all";
        bool windowThemed = false;
        void Page(string id)
        {
            bodyScroll.StopAnimation();
            body.Children.Clear(); card = null; scroll.ScrollToTop();
            pageTitle.Text = pages.First(x => x.Id == id).Name;
            foreach (var pair in buttons)
            {
                bool active = pair.Key == id;
                pair.Value.Button.Background = active ? selectionAccent : Brushes.Transparent;
                pair.Value.Text.Foreground = active ? accent : ink;
                pair.Value.Text.FontWeight = active ? FontWeights.SemiBold : FontWeights.Normal;
                pair.Value.IconSlot.Child = Glyph(pair.Value.GlyphName, active ? accent : mutedInk, 15, 1.65);
            }
            switch (id)
            {
                case "general":
                    Group(L("Interface", "Giao diện"));
                    SelectRow(I18n.T("Interface language"), I18n.Enabled.Select(x=>Opt(x,I18n.Languages[x])), prefs.UiLanguage, v => { prefs.UiLanguage=v; prefs.Save(); if(v!=I18n.Language && PopupTheme.Show(win,I18n.T("Restart to apply the language?"),I18n.T("Interface language"),MessageBoxButton.YesNo)==MessageBoxResult.Yes){ try{System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Environment.ProcessPath!){UseShellExecute=true}); win.Close(); Close();}catch(Exception ex){status.Text=ex.Message;} } });
                    Switch(L("Open at login","Mở khi đăng nhập"), LaunchAtLoginEnabled(), v => { SetLaunchAtLogin(v); Page(id); }, L("Launch Open Media Player when signing in to Windows. Installed builds only.","Mở Open Media Player khi đăng nhập Windows. Chỉ dùng cho bản đã cài."), !IsTemporaryPreview());
                    Switch(L("Hide window at login","Ẩn cửa sổ khi đăng nhập"), prefs.HideWindowAtLogin, v => { prefs.HideWindowAtLogin = v; if (LaunchAtLoginEnabled()) SetLaunchAtLogin(true); }, L("Start minimized when opened automatically at login.","Khởi động thu nhỏ khi tự mở lúc đăng nhập."), !IsTemporaryPreview() && LaunchAtLoginEnabled());
                    Switch(I18n.T("Always on top"), prefs.AlwaysOnTop, v => { prefs.AlwaysOnTop = v; Topmost = v; });
                    Group(L("Library", "Thư viện"));
                    Switch(I18n.T("Auto-refresh library every minute"), prefs.AutoRefresh, v => prefs.AutoRefresh = v);
                    Switch(I18n.T("Show recommendations button"), prefs.ShowRecommendations, v => { prefs.ShowRecommendations = v; if (recommendationControl != null) recommendationControl.Visibility = v ? Visibility.Visible : Visibility.Collapsed; }, I18n.T("Local Bayesian model. History and preferences stay on this device; no data is shared."));
                    Group(L("System", "Hệ thống"));
                    ActionRow(I18n.T("Make default media player…"), L("Set default","Đặt mặc định"), () => ShowDefaultGroupDialog(win));
                    ActionRow(I18n.T("Remove startup video"), L("Remove","Bỏ"), () => { prefs.StartupVideo = null; prefs.Save(); Page(id); });
                    break;
                case "appearance":
                    Group(L("Theme and effects","Chủ đề và hiệu ứng"));
                    SelectRow(I18n.T("Theme"), new[]{"Graphite Purple","Midnight Blue","Pure Black","Light Minimal","Forest Green"}.Select(x => Opt(x,I18n.T(x))), prefs.Theme, v => { prefs.Theme = v; ApplyTheme(); Render(); win.Background = surface; win.Foreground = ink; windowThemed = false; Page(id); });
                    Switch(L("Enable all effects","Bật toàn bộ hiệu ứng"), !prefs.DisableEffects, v => prefs.DisableEffects = !v, L("Disable animations and audio fades for immediate controls.","Tắt chuyển cảnh và fade âm thanh để điều khiển ngay lập tức."));
                    Group(I18n.T("Playback control size"));
                    void Size(string key, bool full, bool height) => SliderRow(I18n.T(key), height ? TransportHeightPreference(full) : TransportButtonPreference(full), height ? .9 : .7, 2, .05, v => { if(height){if(full)prefs.FullscreenTransportHeightScale=v;else prefs.WindowTransportHeightScale=v;}else{if(full)prefs.FullscreenTransportButtonScale=v;else prefs.WindowTransportButtonScale=v;} QueueTransportScale(); }, v => Math.Round(v*100)+"%");
                    Size("Windowed player buttons", false, false); Size("Windowed control bar height", false, true); Size("Fullscreen player buttons", true, false); Size("Fullscreen control bar height", true, true);
                    ActionRow(I18n.T("Reset defaults"), L("Reset","Khôi phục"), () => { prefs.WindowTransportButtonScale = prefs.WindowTransportHeightScale = prefs.FullscreenTransportButtonScale = prefs.FullscreenTransportHeightScale = 1; prefs.Save(); QueueTransportScale(); Page(id); });
                    Group(L("Library layout","Bố cục thư viện"));
                    SliderRow(L("Thumbnail size","Kích thước ảnh thu nhỏ"), prefs.LibraryCardDensity, 110, 250, 20, v => { prefs.LibraryCardDensity = v; RelayoutLibraryGrid(); }, v => v.ToString("0")+" px");
                    break;
                case "playback":
                    Group(L("Resume playback","Tiếp tục phát"));
                    Switch(I18n.T("Show last media on startup"), prefs.ReopenLastFile, v => { prefs.ReopenLastFile = v; Page(id); });
                    Switch(I18n.T("Resume last playback position"), prefs.RestoreLastPosition, v => prefs.RestoreLastPosition = v, "", prefs.ReopenLastFile);
                    Switch(I18n.T("Play automatically on reopening"), prefs.AutoplayRestoredFile, v => prefs.AutoplayRestoredFile = v, "", prefs.ReopenLastFile);
                    Switch(I18n.T("Resume unfinished videos"), prefs.ResumeUnfinishedVideos, v => prefs.ResumeUnfinishedVideos = v, I18n.T("When opening a video again, continue from its saved position instead of the beginning."));
                    Group(L("Controls and windows","Điều khiển và cửa sổ"));
                    Switch(I18n.T("Show quick playback controls"), prefs.QuickControls, v => { prefs.QuickControls = v; ConfigureQuickControls(); Page(id); });
                    Switch(L("Combine quick controls","Gộp điều khiển nhanh"), prefs.CombinedQuickControls, v => { prefs.CombinedQuickControls = v; ConfigureQuickControls(); }, L("Single click: play/pause · double: next · triple: previous", "Một lần: phát/tạm dừng · hai lần: tiếp · ba lần: trước"), prefs.QuickControls);
                    Switch(I18n.T("Auto picture in picture"), prefs.AutoPiP, v => prefs.AutoPiP = v);
                    Switch(L("Keep display awake for video","Giữ màn hình sáng khi xem video"), prefs.KeepDisplayAwake, v => prefs.KeepDisplayAwake = v);
                    Switch(L("Keep display awake for music","Giữ màn hình sáng khi nghe nhạc"), prefs.KeepDisplayAwakeForMusic, v => prefs.KeepDisplayAwakeForMusic = v);
                    if (prefs.StartupVideo is Entry pinned)
                    {
                        Group(I18n.T("Play this video at startup"));
                        ActionRow(pinned.Name, I18n.T("Remove startup video"), () => { prefs.StartupVideo = null; prefs.Save(); Page(id); });
                    }
                    break;
                case "gestures":
                    Group(L("Gesture controls","Điều khiển cử chỉ"));
                    Switch(I18n.T("Trackpad gestures"), prefs.MediaGestures, v => { prefs.MediaGestures = v; CancelSwipe(); Page(id); });
                    Switch(I18n.T("Two-finger swipe to change media"), prefs.HorizontalSwipe, v => { prefs.HorizontalSwipe = v; CancelSwipe(); }, "", prefs.MediaGestures);
                    Switch(L("Reverse swipe direction","Đảo chiều vuốt"), prefs.InvertSwipeDirection, v => { prefs.InvertSwipeDirection = v; CancelSwipe(); }, L("Follows Windows Precision Touchpad automatically. Enable if your laptop driver sends reversed swipes.","Tự động theo cài đặt Touchpad Windows. Bật nếu driver bàn di chuột bị ngược chiều."), prefs.MediaGestures);
                    Group(L("Gesture guide category","Nhóm thao tác"));
                    SelectRow(L("Show gestures for","Hiện thao tác cho"),new[]{Opt("all",L("All gestures","Tất cả")),Opt("music",I18n.T("Music")),Opt("video",I18n.T("Videos")),Opt("photos",I18n.T("Photos")),Opt("iptv",I18n.T("IPTV / Streams")),Opt("files",L("File management","Quản lý tệp"))},gestureCategory,v=>{gestureCategory=v;win.Dispatcher.BeginInvoke(new Action(()=>Page(id)));});
                    bool Scope(params string[] types)=>gestureCategory=="all"||types.Contains(gestureCategory);
                    if(Scope("music","video","photos","iptv")){
                        Group(L("Media navigation","Điều hướng nội dung"));
                        GestureNote("M12 19V5 M6 11l6-6 6 6",L("Swipe up","Vuốt lên"),L("Enter fullscreen.","Vào toàn màn hình."));
                        GestureNote("M12 5v14 M6 13l6 6 6-6",L("Swipe down","Vuốt xuống"),L("Exit fullscreen or return to the library.","Thoát toàn màn hình hoặc trở về thư viện."));
                        GestureNote("M4 12h16 M8 8l-4 4 4 4 M16 8l4 4-4 4",L("Swipe left / right","Vuốt trái / phải"),L("Previous / next media with an interactive preview. Horizontal wheel input also works.","Chuyển nội dung trước/sau với xem trước tương tác. Hỗ trợ cuộn ngang."));
                    }
                    if(Scope("video","photos","iptv")){
                        Group(L("Zoom and viewport","Thu phóng và khung nhìn"));
                        GestureNote("M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18 M8 12h8 M12 8v8",L("Spread two fingers","Tách hai ngón"),L("Zoom in around the pointer on photos and around the crop position on supported videos.","Phóng ảnh tại con trỏ, phóng video tại vùng cắt nếu được hỗ trợ."));
                        GestureNote("M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18 M8 12h8",L("Pinch two fingers","Chụm hai ngón"),L("Zoom out.","Thu nhỏ."));
                        GestureNote("M12 3v18 M3 12h18 M9 6l3-3 3 3 M9 18l3 3 3-3 M6 9l-3 3 3 3 M18 9l3 3-3 3",L("Pan while zoomed","Kéo khi đã phóng"),L("Pan a photo or a supported VLC video using a bounded crop.","Kéo ảnh hoặc video VLC được hỗ trợ trong giới hạn vùng cắt."));
                        GestureNote("M5 8h14 M15 4l4 4-4 4 M19 16H5 M9 12l-4 4 4 4",L("Swipe past the edge","Vuốt qua mép"),L("Switch media after reaching the horizontal edge of a zoomed photo/video.","Đổi nội dung khi vuốt quá mép ngang ảnh/video đang phóng."));
                        if(Scope("photos"))GestureNote("M20 12a8 8 0 1 1-2.34-5.66L20 9 M20 4v5h-5",L("Rotate with two fingers","Xoay hai ngón"),L("Rotate photos with angle snapping.","Xoay ảnh có bắt góc."));
                        if(Scope("video"))GestureNote("M20 12a8 8 0 1 1-2.34-5.66L20 9 M20 4v5h-5",L("Rotate with two fingers (experimental)","Xoay hai ngón (thử nghiệm)"),L("Turn a local seekable video by 90° when the gesture ends. Decoder restarts; unavailable while casting or in PiP.","Xoay video cục bộ có thể tua theo bước 90° khi kết thúc thao tác. Bộ giải mã khởi động lại; không hỗ trợ khi Cast hoặc PiP."));
                        if(Scope("photos"))GestureNote("M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16 M12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6",L("Double tap","Chạm hai lần"),L("Toggle between normal and enlarged photo view.","Đổi giữa ảnh bình thường và ảnh phóng."));
                        GestureNote("M12 4v16 M8 8l4-4 4 4 M8 16l4 4 4-4",L("Mouse wheel","Cuộn chuột"),L("Wheel or Ctrl + wheel zooms.","Cuộn hoặc Ctrl + cuộn để thu phóng."));
                        GestureNote("M12 3v18 M3 12h18 M9 6l3-3 3 3 M9 18l3 3 3-3 M6 9l-3 3 3 3 M18 9l3 3-3 3",L("Mouse drag","Kéo chuột"),L("Drag a zoomed photo or supported video.","Kéo ảnh/video được hỗ trợ đang phóng."));
                        GestureNote("M4 9V4h5 M20 9V4h-5 M4 15v5h5 M20 15v5h-5",L("Double-click","Nhấp đúp"),L("Toggle fullscreen.","Đổi chế độ toàn màn hình."));
                        if(Scope("video","iptv"))GestureNote("M8 5l11 7-11 7z",L("Single click","Nhấp một lần"),L("Toggle video playback.","Phát / tạm dừng video."));
                        Note("0  "+L("Reset view","Đặt lại khung nhìn"),L("Restore zoom and position.","Khôi phục độ phóng và vị trí."));
                    }
                    if(Scope("music","video","photos","iptv"))GestureNote("M3 6h18v12H3z M7 10h2 M11 10h2 M15 10h2 M7 14h10",L("Keyboard","Bàn phím"),L("See Keyboard shortcuts for available keys.","Xem mục Phím tắt để biết các phím."));
                    if(Scope("files")){
                        Group(L("Library gestures","Thao tác thư viện"));
                        GestureNote("M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18 M8 12h8 M12 8v8",L("Spread / Ctrl + wheel up","Tách ngón / Ctrl + cuộn lên"),L("Increase thumbnail size.","Tăng kích thước ảnh thu nhỏ."));
                        GestureNote("M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18 M8 12h8",L("Pinch / Ctrl + wheel down","Chụm ngón / Ctrl + cuộn xuống"),L("Decrease thumbnail size. Independent of media trackpad gestures.","Giảm kích thước ảnh thu nhỏ. Độc lập với thao tác trackpad nội dung."));
                        GestureNote("M4 4h6v6H4z M14 4h6v6h-6z M4 14h6v6H4z M14 14h6v6h-6z",L("Grid density menu","Menu mật độ lưới"),L("Right-click the grid layout button to choose small, medium or large thumbnails.","Nhấp chuột phải vào nút bố cục lưới để chọn ảnh nhỏ, vừa hoặc lớn."));
                        GestureNote("M12 4v16 M8 8l4-4 4 4 M8 16l4 4 4-4",L("Scroll","Cuộn"),L("Normal library scrolling.","Cuộn thư viện bình thường."));
                        GestureNote("M5 6h14 M5 12h14 M5 18h14",L("Context menu","Menu ngữ cảnh"),L("Right-click media to manage it.","Nhấp chuột phải vào nội dung để quản lý."));
                        GestureNote("M4 12h12 M12 8l4 4-4 4 M20 5v14",L("Drag files & reorder","Kéo tệp & sắp xếp"),L("Drop files from Explorer to open them, or drag rows in saved collections and the music queue to reorder.","Thả tệp từ Explorer để mở, hoặc kéo thả hàng trong bộ sưu tập đã lưu và hàng đợi nhạc để sắp xếp."));
                    }
                    if(Scope("video","iptv")){
                        Group(L("Picture in picture","Cửa sổ nổi"));
                        GestureNote("M3 5h18v14H3z M12 12h6v4h-6z",L("Picture in picture gestures","Cử chỉ cửa sổ nổi"),L("Pinch or Ctrl + wheel to resize, drag to move, double-click to close.","Chụm ngón hoặc Ctrl + cuộn để đổi kích thước, kéo để di chuyển, nhấp đúp để đóng."));
                    }
                    Note(L("Windows input notes","Ghi chú thao tác Windows"),L("Some Precision Touchpad drivers reserve multi-finger gestures for Windows; quarter-turn video rotation is experimental (software decode, disabled in PiP/Cast).","Một số driver Precision Touchpad giữ cử chỉ nhiều ngón cho Windows; xoay video 90° ở chế độ thử nghiệm (giải mã phần mềm, không hỗ trợ trong PiP/Cast)."));
                    break;
                case "shortcuts":
                    Group(L("Playback and navigation","Phát và điều hướng"));
                    foreach (var item in ShortcutPolicy.Actions)
                    {
                        var action=item;
                        ActionRow(L(action.English,action.Vietnamese),ShortcutPolicy.Display(prefs.ShortcutOverrides,action),()=>{CaptureShortcut(win,action);Page("shortcuts");});
                    }
                    Note(L("Escape / Enter","Esc / Enter"),L("Reserved for navigation and dialogs","Dành cho điều hướng và hộp thoại"));
                    ActionRow(L("Restore defaults","Khôi phục mặc định"),L("Reset","Đặt lại"),()=>{prefs.ShortcutOverrides.Clear();prefs.Save();Page("shortcuts");});
                    break;
                case "slideshow":
                    Group(L("Playback","Phát trình chiếu"));
                    Switch(I18n.T("Start slideshow on launch"), prefs.SlideshowAutoStart, v => prefs.SlideshowAutoStart = v);
                    Switch(I18n.T("Fullscreen"), prefs.SlideshowFullscreen, v => prefs.SlideshowFullscreen = v);
                    Switch(I18n.T("Loop slideshow"), prefs.SlideshowLoop, v => prefs.SlideshowLoop = v);
                    Switch(I18n.T("Shuffle"), prefs.SlideshowShuffle, v => prefs.SlideshowShuffle = v);
                    SelectRow(I18n.T("Time per photo"), new[]{2,3,5,8,10,15,30,60}.Select(s=>Opt(s.ToString(),I18n.T("{0} seconds",s.ToString()))), new[]{2,3,5,8,10,15,30,60}.OrderBy(s=>Math.Abs(s-prefs.SlideshowSeconds)).First().ToString(), v=>{if(double.TryParse(v,out var s)){prefs.SlideshowSeconds=s;slideshowTimer.Interval=TimeSpan.FromSeconds(s);}});
                    Switch(L("Pair portrait photos","Ghép hai ảnh dọc"),prefs.SlideshowPairPortraits,v=>prefs.SlideshowPairPortraits=v);
                    Group(L("Appearance","Giao diện"));
                    SelectRow(L("Transition","Chuyển cảnh"),new[]{Opt("none",I18n.T("None")),Opt("fade",I18n.T("Fade")),Opt("slide",L("Slide","Trượt")),Opt("zoom",L("Zoom","Thu phóng")),Opt("random",L("Random","Ngẫu nhiên"))},prefs.SlideshowEffect,v=>prefs.SlideshowEffect=v);
                    SliderRow(L("Transition duration","Thời gian chuyển cảnh"),prefs.SlideshowTransitionSeconds,.2,1.5,.1,v=>prefs.SlideshowTransitionSeconds=v,v=>v.ToString("0.0")+" s");
                    SliderRow(L("Corner radius","Bo góc ảnh"),prefs.SlideshowCornerRadius,0,32,1,v=>prefs.SlideshowCornerRadius=v,v=>v.ToString("0")+" px");
                    var bgRow=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
                    bgRow.Children.Add(new Border{Width=20,Height=20,CornerRadius=new CornerRadius(10),BorderBrush=outline,BorderThickness=new Thickness(1),Background=new SolidColorBrush(ParseSlideColor(prefs.SlideshowBackground)),Margin=new Thickness(0,0,8,0)});
                    bgRow.Children.Add(B(prefs.SlideshowBackground,()=>{EditSlideshowBackground(win);Page("slideshow");}));
                    Row(L("Background color","Màu nền"),bgRow);
                    var musicButtons=new WrapPanel();
                    musicButtons.Children.Add(B(L("Choose music…","Chọn nhạc…"),()=>{ChoosePhotoMusic();Page("slideshow");}));
                    if(prefs.SlideshowMusic.Count>0)musicButtons.Children.Add(B(L("Clear","Xóa"),()=>{prefs.SlideshowMusic.Clear();prefs.Save();Page("slideshow");}));
                    Row(L("Background music","Nhạc nền"),musicButtons,prefs.SlideshowMusic.Count>0?L("{0} tracks selected","Đã chọn {0} bài").Replace("{0}",prefs.SlideshowMusic.Count.ToString()):L("No background music selected.","Chưa chọn nhạc nền."));
                    ActionRow(L("Start slideshow","Bắt đầu trình chiếu"), L("Start","Bắt đầu"), () => { if(currentMode=="photo"){win.Close(); ShowSlideshowSheet();} }, L("Open a photo first.","Hãy mở một ảnh trước."));
                    break;
                case "metadata":
                    Group(L("Artwork & lyrics","Ảnh bìa và lời nhạc"));
                    ActionRow(L("Refresh current media","Làm mới thông tin nội dung"),L("Refresh","Làm mới"),()=>{if(current!=null){enrichment?.Cancel();_=Enrich(current);}});
                    Switch(I18n.T("Automatically look up metadata online (opt-in)"), prefs.Online, v => { prefs.Online = v; enrichment?.Cancel(); if(v&&current!=null)_=Enrich(current); });
                    Switch(I18n.T("Save music tags into files"), prefs.EmbedMusicMetadata, v => prefs.EmbedMusicMetadata = v, I18n.T("When idle, add missing artwork, song information and lyrics to supported local music files without re-encoding audio."));
                    Switch(L("Click lyrics to seek","Nhấp lời nhạc để tua"), prefs.LyricSeek, v => prefs.LyricSeek = v);
                    Group(L("Cover restoration (OMP-cover-exchange-v1)","Phục hồi ảnh bìa (OMP-cover-exchange-v1)"));
                    SelectRow(L("Prompt mode","Chế độ prompt"), new[]{Opt("algorithm",L("HD algorithm","Thuật toán HD")),Opt("ai",L("AI algorithm · 100%","Thuật toán AI · 100%"))}, prefs.CoverPromptMode, v => prefs.CoverPromptMode = v);
                    ActionRow(L("Copy AI cover package","Sao chép gói ảnh bìa AI"),L("Copy AI package","Sao chép gói AI"),()=>CopyAiCoverPackage(win),L("Exports OMP-Covers.zip + prompt TXT to clipboard.","Xuất OMP-Covers.zip + tệp prompt vào bộ nhớ tạm."));
                    ActionRow(L("Export saved covers","Xuất ảnh bìa đã lưu"),L("Export ZIP","Xuất ZIP"),()=>ExportLibraryArchive(false));
                    ActionRow(L("Restore saved covers","Khôi phục ảnh bìa đã lưu"),L("Import ZIP","Nhập ZIP"),ImportCoverArchive,L("Matches local tracks without changing media files.","Khớp bài nhạc cục bộ, không sửa tệp media."));
                    var promptTools=new WrapPanel();
                    promptTools.Children.Add(B(L("Copy Prompt TXT","Chép Prompt TXT"),CopyCoverPromptText));
                    promptTools.Children.Add(B(L("Short command","Lệnh ngắn"),CopyCoverShortCommand));
                    if(lastExportedCoverZip!=null||lastExportedPromptTxt!=null)promptTools.Children.Add(B(L("Show files","Mở thư mục"),ShowLastCoverExportInExplorer));
                    Row(L("Prompt tools","Công cụ prompt"),promptTools);
                    ActionRow(L("Compare two cover ZIPs","Đối chiếu hai ZIP ảnh bìa"),L("Compare ZIPs","So sánh ZIP"),()=>ShowCoverZipComparison(win),L("Preview original vs restored covers side by side.","Xem đối chiếu bản gốc và bản phục hồi cạnh nhau."));
                    Group(L("Lyrics & providers","Lời nhạc & nhà cung cấp"));
                    ActionRow(L("Export all available lyrics","Xuất toàn bộ lời nhạc có sẵn"),L("Export ZIP","Xuất ZIP"),()=>ExportLibraryArchive(true));
                    Secret(I18n.T("TMDB read access token"), tmdb, s => tmdb = s);
                    Note(L("Provider privacy","Riêng tư nhà cung cấp"), I18n.T("Only media metadata is sent to providers. Keys remain in memory. Uses TMDB API; not endorsed by TMDB."));
                    break;
                case "subtitles":
                    Group(L("Subtitles","Phụ đề"));
                    Switch(L("Automatically find subtitles","Tự tìm phụ đề"), prefs.AutoFindSubtitles, v=>prefs.AutoFindSubtitles=v,L("Search by video filename when online lookup is enabled; guest search works without a key.","Tìm theo tên video khi bật tra cứu trực tuyến; tìm khách không cần khóa."));
                    ActionRow(I18n.T("Subtitle style"), L("Customize","Tùy chỉnh"), SubtitleStyle);
                    SelectRow(L("Search language","Ngôn ngữ tìm kiếm"), new[]{"vi","en","zh-cn","ja","ko","th","fr","de","es","ru","id","ms"}.Select(x=>Opt(x,I18n.Languages.TryGetValue(x,out var n)?n:x)), prefs.Language, v => prefs.Language=v);
                    var advStack = new StackPanel { Margin = new Thickness(0, 8, 0, 4) };
                    void AdvSecret(string lbl, string val, Action<string> set)
                    {
                        var g = new Grid { Margin = new Thickness(0, 6, 0, 6) };
                        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
                        g.Children.Add(new TextBlock { Text = lbl, Foreground = ink, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 12, 0), TextWrapping = TextWrapping.Wrap });
                        var box = new PasswordBox { Password = val, Width = 170, MinHeight = 30, Padding = new Thickness(6), Background = surface, Foreground = ink, BorderBrush = outline };
                        box.PasswordChanged += (_, _) => set(box.Password);
                        Grid.SetColumn(box, 1); g.Children.Add(box); advStack.Children.Add(g);
                    }
                    AdvSecret(I18n.T("OpenSubtitles API key"), subKey, s => subKey = s);
                    AdvSecret(I18n.T("OpenSubtitles access token"), subToken, s => subToken = s);
                    AdvSecret(L("SubDL API key","Khóa API SubDL"), subdlKey, v => subdlKey = v);
                    advStack.Children.Add(new TextBlock { Text = L("Optional. Keys remain in memory for this session.", "Tùy chọn. Khóa chỉ lưu trong bộ nhớ phiên này."), Foreground = mutedInk, FontSize = 11.5, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 4, 0, 0) });
                    var expander = new Expander { Header = L("Advanced providers", "Nhà cung cấp nâng cao"), Foreground = ink, IsExpanded = subKey.Length > 0 || subToken.Length > 0 || subdlKey.Length > 0, Content = advStack, Margin = new Thickness(0, 8, 0, 8) };
                    Add(expander);
                    break;
                case "updates":
                    Group(L("Installed application","Ứng dụng đã cài"));
                    Note(I18n.T("Current version"), RunningVersion);
                    Note(L("Build","Bản dựng"), RunningBuild);
                    Note(L("Channel","Kênh"), "Lab · Windows x64");
                    ActionRow(L("Nightly","Nightly"),L("Check Nightly","Kiểm tra Nightly"),ShowLabReleasePicker,L("Install verified Lab/Nightly releases or CI builds (ZIP).","Cài bản Lab/Nightly đã xác minh hoặc bản CI (ZIP)."));
                    ActionRow(L("Stable","Stable"),L("Check Stable","Kiểm tra Stable"),ShowStableReleasePicker,L("Install verified Stable releases without GitHub login.","Cài bản Stable đã xác minh, không cần đăng nhập GitHub."));
                    break;
                case "debug":
                    Group(L("Diagnostics","Chẩn đoán"));
                    Switch(L("Enable debug logging","Bật ghi nhật ký gỡ lỗi"), prefs.DebugEnabled, v => { prefs.DebugEnabled = v; if (!v) debugEvents.Clear(); Page(id); });
                    var inlineLog = new TextBox { IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, Height = 210, FontFamily = new FontFamily("Consolas"), FontSize = 11, Margin = new Thickness(0, 6, 0, 8), Text = prefs.DebugEnabled ? BuildDebugReport() : "" };
                    var debugBar = new WrapPanel { Margin = new Thickness(0, 6, 0, 4), IsEnabled = prefs.DebugEnabled };
                    var copiedHint = new TextBlock { Foreground = mutedInk, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 0, 0) };
                    debugBar.Children.Add(B(L("Refresh log","Làm mới"), () => inlineLog.Text = BuildDebugReport()));
                    debugBar.Children.Add(B(L("Copy debug log","Sao chép nhật ký"), () => { inlineLog.Text = BuildDebugReport(); try { Clipboard.SetText(inlineLog.Text); copiedHint.Text = L("Copied","Đã sao chép"); } catch (Exception ex) { copiedHint.Text = ex.Message; } }));
                    debugBar.Children.Add(B(L("Open log window","Mở cửa sổ nhật ký"), ShowDebug));
                    debugBar.Children.Add(copiedHint);
                    Add(debugBar);
                    Add(inlineLog);
                    break;
                case "credits":
                    Group(L("About Open Media Player","Về Open Media Player"));
                    Note("Open Media Player · " + RunningVersion, "Lab · Windows x64 · GPL-3.0");
                    Add(TrisanghyCredits());
                    break;
            }
            if (!windowThemed) { windowThemed = true; PopupTheme.Apply(win); }
            else PopupTheme.ApplySubtree(win, body);
        }
        foreach (var item in pages)
        {
            var id = item.Id;
            var iconSlot = new Border { Width = 18, Height = 18, Margin = new Thickness(0, 0, 9, 0), Child = Glyph(item.GlyphName, mutedInk, 15, 1.65) };
            var labelText = new TextBlock { Text = item.Name, VerticalAlignment = VerticalAlignment.Center, Foreground = ink, TextTrimming = TextTrimming.CharacterEllipsis };
            var rowPanel = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            rowPanel.Children.Add(iconSlot);
            rowPanel.Children.Add(labelText);
            var btn = B("", () => Page(id));
            btn.Content = rowPanel;
            btn.Background = Brushes.Transparent;
            btn.HorizontalContentAlignment = HorizontalAlignment.Left;
            btn.Padding = new Thickness(10, 6, 8, 6);
            btn.Margin = new Thickness(0, 2, 0, 2);
            btn.MinHeight = 36;
            StyleNavButton(btn);
            buttons[id] = (btn, labelText, item.GlyphName, iconSlot);
            side.Children.Add(btn);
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
                    if (prefs.Theme == "Graphite Purple" || !capturePath.Contains("theme-audit-win"))
                    {
                        foreach (var page in pages.Where(p => p.Id != "general"))
                        {
                            Page(page.Id); win.UpdateLayout();
                            CaptureAuditDialog(win, root, System.IO.Path.Combine(System.IO.Path.GetDirectoryName(capturePath)!, System.IO.Path.GetFileNameWithoutExtension(capturePath) + "-" + page.Id + ".png"));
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

    internal string BuildDebugReport()
    {
        return "Open Media Player Debug\nVersion: " + RunningBuild +
            "\nOS: " + Environment.OSVersion +
            "\n" + DebugVideoState() +
            $"\ntvDisplay={tvDisplayWindow != null} lanTv={tvReceiver?.IsRunning == true} slideshow={SlideshowActive} slidePending={slideshowNavigator.PendingSteps} photoCache={photoDecodeCache.Count}" +
            "\nRecent events:\n" + string.Join("\n", debugEvents);
    }

    internal void SaveWindowPlacement()
    {
        if (Environment.GetEnvironmentVariable("CI") == "true" || videoFocus || photoFocus || fullscreen) return;
        try
        {
            var r = WindowState == WindowState.Normal ? new Rect(Left, Top, Width, Height) : RestoreBounds;
            if (r.Width >= 400 && r.Height >= 300 && double.IsFinite(r.Left) && double.IsFinite(r.Top))
            {
                prefs.WindowLeft = r.Left;
                prefs.WindowTop = r.Top;
                prefs.WindowWidth = r.Width;
                prefs.WindowHeight = r.Height;
                prefs.WindowMaximized = WindowState == WindowState.Maximized;
                prefs.Save();
            }
        }
        catch (Exception ex) { System.Diagnostics.Debug.WriteLine($"SaveWindowPlacement failed: {ex.Message}"); /* Non-fatal: failing to persist window placement should not interrupt closing or playback. */ }
    }

    internal void RestoreWindowPlacement()
    {
        if (Environment.GetEnvironmentVariable("CI") == "true") return;
        if (!prefs.WindowLeft.HasValue || !prefs.WindowTop.HasValue || !prefs.WindowWidth.HasValue || !prefs.WindowHeight.HasValue) return;
        var saved = new Rect(prefs.WindowLeft.Value, prefs.WindowTop.Value, Math.Max(640, prefs.WindowWidth.Value), Math.Max(420, prefs.WindowHeight.Value));
        var areas = MonitorGeometry.AllDisplays().Select(d => d.WorkAreaDip).ToList();
        var recovered = MonitorGeometry.RecoverPlacement(saved, areas);
        Left = recovered.Left;
        Top = recovered.Top;
        Width = recovered.Width;
        Height = recovered.Height;
        if (prefs.WindowMaximized) WindowState = WindowState.Maximized;
    }

    internal void ShowDefaultGroupDialog(Window? owner = null)
    {
        var host = owner ?? this;
        var win = new Window
        {
            Title = I18n.T("Default media player"),
            Owner = host,
            Width = 460,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            Background = surface,
            Foreground = ink,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false
        };
        var body = new StackPanel { Margin = new Thickness(20) };
        body.Children.Add(new TextBlock { Text = I18n.T("Make Open Media Player your default?"), FontSize = 17, FontWeight = FontWeights.SemiBold, Foreground = ink, TextWrapping = TextWrapping.Wrap });
        body.Children.Add(new TextBlock { Text = L("Choose default media groups", "Chọn nhóm định dạng mặc định"), Foreground = mutedInk, Margin = new Thickness(0, 6, 0, 12), TextWrapping = TextWrapping.Wrap });

        CheckBox MakeGroup(string label, bool initial, Action<bool> set)
        {
            var cb = new CheckBox { Content = label, IsChecked = initial, Foreground = ink, Margin = new Thickness(0, 5, 0, 5) };
            cb.Checked += (_, _) => set(true);
            cb.Unchecked += (_, _) => set(false);
            return cb;
        }
        var cVideo = MakeGroup(I18n.T("Videos"), prefs.DefaultGroupVideo, v => prefs.DefaultGroupVideo = v);
        var cAudio = MakeGroup(I18n.T("Music"), prefs.DefaultGroupAudio, v => prefs.DefaultGroupAudio = v);
        var cPhoto = MakeGroup(I18n.T("Photos"), prefs.DefaultGroupImages, v => prefs.DefaultGroupImages = v);
        var cList = MakeGroup("M3U / M3U8", prefs.DefaultGroupPlaylists, v => prefs.DefaultGroupPlaylists = v);
        body.Children.Add(cVideo); body.Children.Add(cAudio); body.Children.Add(cPhoto); body.Children.Add(cList);
        body.Children.Add(new TextBlock { Text = L("Windows Settings will open so you can confirm file types. ISO disk images are always excluded.", "Cài đặt Windows sẽ mở để bạn xác nhận định dạng tệp. Tệp ảnh đĩa ISO luôn được loại trừ."), Foreground = mutedInk, FontSize = 11.5, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 10, 0, 14) });

        var buttons = new DockPanel();
        var notNow = B(L("Not now", "Để sau"), () => win.Close());
        var apply = B(L("Set as default", "Đặt làm mặc định"), () =>
        {
            prefs.Save();
            if (!(prefs.DefaultGroupVideo || prefs.DefaultGroupAudio || prefs.DefaultGroupImages || prefs.DefaultGroupPlaylists)) return;
            win.Close();
            RegisterSelectedDefaultGroups();
        });
        apply.Background = accent; apply.Foreground = accentInk; apply.FontWeight = FontWeights.SemiBold;
        void SyncApply() => apply.IsEnabled = prefs.DefaultGroupVideo || prefs.DefaultGroupAudio || prefs.DefaultGroupImages || prefs.DefaultGroupPlaylists;
        cVideo.Click += (_, _) => SyncApply(); cAudio.Click += (_, _) => SyncApply(); cPhoto.Click += (_, _) => SyncApply(); cList.Click += (_, _) => SyncApply();
        SyncApply();
        DockPanel.SetDock(notNow, Dock.Left); DockPanel.SetDock(apply, Dock.Right);
        buttons.Children.Add(notNow); buttons.Children.Add(new FrameworkElement()); buttons.Children.Add(apply);
        body.Children.Add(buttons);
        win.Content = body;
        PopupTheme.Apply(win);
        win.ShowDialog();
    }

    internal void RegisterSelectedDefaultGroups()
    {
        if (IsTemporaryPreview()) { PopupTheme.Show(this, I18n.T("Move the application to a permanent folder first.")); return; }
        try
        {
            var exe = Environment.ProcessPath ?? throw new InvalidOperationException("Missing executable");
            const string progId = "OpenProjects.OpenMediaPlayer.Media";
            const string capability = @"Software\OpenProjects\OpenMediaPlayer\Capabilities";
            using var classes = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\Classes\" + progId);
            classes.SetValue("", "Open Media Player media");
            using (var cmd = classes.CreateSubKey(@"shell\open\command")) cmd.SetValue("", "\"" + exe + "\" \"%1\"");
            using (var icon = classes.CreateSubKey("DefaultIcon")) icon.SetValue("", exe + ",0");
            using var caps = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(capability);
            caps.SetValue("ApplicationName", "Open Media Player");
            caps.SetValue("ApplicationDescription", "Video, music, photos and IPTV playlists");
            using var assoc = caps.CreateSubKey("FileAssociations");
            assoc.DeleteValue(".iso", false);
            using (var iso = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Classes\.iso\OpenWithProgids", true)) iso?.DeleteValue(progId, false);
            var selected = new List<string>();
            if (prefs.DefaultGroupVideo) selected.AddRange(new[] { ".mp4", ".mkv", ".mov", ".avi", ".webm", ".m4v", ".ts", ".mpeg", ".mpg", ".wmv", ".flv", ".vob", ".m2ts", ".3gp", ".ogv" });
            if (prefs.DefaultGroupAudio) selected.AddRange(new[] { ".mp3", ".flac", ".wav", ".aac", ".m4a", ".ogg", ".opus", ".aiff", ".aif", ".wma", ".alac", ".ape", ".mka", ".mid", ".wv", ".tta", ".tak", ".aifc", ".caf", ".w64", ".dsf", ".dff", ".thd", ".oga" });
            if (prefs.DefaultGroupImages) selected.AddRange(new[] { ".jpg", ".jpeg", ".png", ".heic", ".heif", ".gif", ".tiff", ".tif", ".bmp", ".webp" });
            if (prefs.DefaultGroupPlaylists) selected.AddRange(new[] { ".m3u", ".m3u8" });
            foreach (var ext in selected)
            {
                assoc.SetValue(ext, progId);
                using var openWith = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\Classes\" + ext + @"\OpenWithProgids");
                openWith.SetValue(progId, Array.Empty<byte>(), Microsoft.Win32.RegistryValueKind.None);
            }
            using (var reg = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\RegisteredApplications")) reg.SetValue("Open Media Player", capability);
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:defaultapps?registeredAppUser=Open%20Media%20Player") { UseShellExecute = true });
        }
        catch (Exception ex) { PopupTheme.Show(this, ex.Message, I18n.T("Default media player")); }
    }
}
