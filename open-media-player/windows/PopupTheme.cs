using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Data;

namespace OpenMediaPlayer;

/// <summary>
/// Windows equivalent of the Mac self-build popup surface.
/// Every utility window, dialog and message prompt uses the same dark/light
/// surface, rounded controls, typography and native caption colors.
/// </summary>
static class PopupTheme
{
    private static bool installed;
    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<Window, object> EscapeBound = new();
    public static Color? ActiveAccent { get; set; }

    public static void Install(Application app)
    {
        if (installed) return;
        installed = true;
        EventManager.RegisterClassHandler(
            typeof(Window),
            FrameworkElement.LoadedEvent,
            new RoutedEventHandler((sender, _) =>
            {
                if (sender is Window window)
                {
                    ClampToMonitor(window);
                    BindEscapeIfUtility(window);
                    Apply(window);
                }
            }));
        EventManager.RegisterClassHandler(
            typeof(FrameworkElement),
            ContextMenuService.ContextMenuOpeningEvent,
            new ContextMenuEventHandler((sender, _) =>
            {
                if (sender is FrameworkElement element && element.ContextMenu is ContextMenu menu)
                    ApplyContextMenu(menu, Window.GetWindow(element));
            }));
    }

    public static void ClampToMonitor(Window window)
    {
        if (window.WindowState == WindowState.Maximized || window.Tag is string tag && (tag == "TVDisplay" || tag == "PiP"))
            return;
        var area = MonitorGeometry.WorkAreaFor(window);
        if (area.Width < 200 || area.Height < 200) return;
        double maxW = Math.Max(280, area.Width - 20);
        double maxH = Math.Max(220, area.Height - 24);
        if (window.SizeToContent == SizeToContent.Manual)
        {
            if (window.Width > maxW) window.Width = maxW;
            if (window.Height > maxH) window.Height = maxH;
        }
        else
        {
            window.MaxWidth = Math.Min(double.IsInfinity(window.MaxWidth) ? maxW : window.MaxWidth, maxW);
            window.MaxHeight = Math.Min(double.IsInfinity(window.MaxHeight) ? maxH : window.MaxHeight, maxH);
        }
        if (window.MinWidth > maxW) window.MinWidth = maxW;
        if (window.MinHeight > maxH) window.MinHeight = maxH;
        double w = double.IsNaN(window.ActualWidth) || window.ActualWidth <= 0 ? (double.IsNaN(window.Width) ? 480 : window.Width) : window.ActualWidth;
        double h = double.IsNaN(window.ActualHeight) || window.ActualHeight <= 0 ? (double.IsNaN(window.Height) ? 360 : window.Height) : window.ActualHeight;
        if (!double.IsNaN(window.Left) && !double.IsNaN(window.Top))
        {
            var clamped = MonitorGeometry.ClampRect(new Rect(window.Left, window.Top, Math.Min(w, maxW), Math.Min(h, maxH)), area);
            window.Left = clamped.Left;
            window.Top = clamped.Top;
        }
    }

    private static void BindEscapeIfUtility(Window window)
    {
        if (window.Owner == null || window.Tag is string tag && (tag == "NoAutoEscape" || tag == "TVDisplay" || tag == "PiP")) return;
        if (EscapeBound.TryGetValue(window, out _)) return;
        EscapeBound.Add(window, new object());
        window.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape || e.Handled) return;
            if (window.Tag is string t && t == "BusyModal") return;
            e.Handled = true;
            try { window.Close(); } catch { }
        };
    }

    public static void ApplyAllOpenWindows(Window main, Brush bg, Brush fg, Color accent)
    {
        ActiveAccent = accent;
        if (Application.Current == null) return;
        foreach (var win in Application.Current.Windows.OfType<Window>())
        {
            if (ReferenceEquals(win, main)) continue;
            if (win.Tag is string tag && (tag == "TVDisplay" || tag == "PiP")) continue;
            win.Background = bg;
            win.Foreground = fg;
            Apply(win);
        }
    }

    public static void Apply(Window window)
    {
        var (surface, foreground, accent, field, border) = Palette(window);

        window.FontFamily ??= new FontFamily("Segoe UI");
        if (window.FontSize <= 0) window.FontSize = 13;
        var fgBrush = new SolidColorBrush(foreground); fgBrush.Freeze();
        var fieldBrush = new SolidColorBrush(field); fieldBrush.Freeze();
        var accentBrush = new SolidColorBrush(accent); accentBrush.Freeze();
        var borderBrush = new SolidColorBrush(border); borderBrush.Freeze();
        window.Resources[typeof(ScrollBar)] = ScrollStyle(borderBrush);
        window.Resources[SystemColors.WindowBrushKey] = fieldBrush;
        window.Resources[SystemColors.WindowTextBrushKey] = fgBrush;
        window.Resources[SystemColors.ControlBrushKey] = fieldBrush;
        window.Resources[SystemColors.ControlTextBrushKey] = fgBrush;
        window.Resources[SystemColors.HighlightBrushKey] = accentBrush;
        if (window.Content is DependencyObject content)
            StyleTree(content, foreground, accent, field, border);

        WindowChromeTheme.Apply(window);
    }

    public static void ApplySubtree(Window window, DependencyObject subtree)
    {
        var (_, foreground, accent, field, border) = Palette(window);
        StyleTree(subtree, foreground, accent, field, border);
    }

    private static (Color surface, Color foreground, Color accent, Color field, Color border) Palette(Window window)
    {
        var surface = Solid(window.Background) ?? Color.FromRgb(22, 20, 26);
        var foreground = Solid(window.Foreground) ?? Color.FromRgb(235, 235, 242);
        var light = Luminance(surface) > 0.58;
        var accent = ActiveAccent ?? (light ? Color.FromRgb(115, 71, 191) : Color.FromRgb(161, 168, 204));
        var field = light ? Color.FromRgb(248, 248, 250) : Blend(surface, foreground, 0.035);
        var border = light ? Color.FromRgb(215, 213, 224) : Blend(surface, foreground, 0.13);
        return (surface, foreground, accent, field, border);
    }

    public static MessageBoxResult Show(
        Window? owner,
        string message,
        string? title = null,
        MessageBoxButton buttons = MessageBoxButton.OK,
        MessageBoxImage image = MessageBoxImage.None,
        MessageBoxResult defaultResult = MessageBoxResult.None)
    {
        var parent = owner ?? Application.Current?.Windows.OfType<Window>().FirstOrDefault(w => w.IsActive);
        var surface = Solid(parent?.Background) ?? Color.FromRgb(22, 20, 26);
        var foreground = Solid(parent?.Foreground) ?? Color.FromRgb(235, 235, 242);
        var light = Luminance(surface) > 0.58;
        var accent = light ? Color.FromRgb(115, 71, 191) : Color.FromRgb(161, 168, 204);

        var window = new Window
        {
            Owner = parent,
            Title = title ?? "Open Media Player",
            Width = 430,
            MinWidth = 330,
            MaxWidth = 680,
            SizeToContent = SizeToContent.Height,
            WindowStartupLocation = parent == null ? WindowStartupLocation.CenterScreen : WindowStartupLocation.CenterOwner,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false,
            Background = new SolidColorBrush(surface),
            Foreground = new SolidColorBrush(foreground)
        };

        var root = new Border
        {
            Padding = new Thickness(20, 18, 20, 16),
            Background = new SolidColorBrush(surface)
        };
        var layout = new DockPanel();
        root.Child = layout;

        var body = new StackPanel { Orientation = Orientation.Horizontal };
        if (image != MessageBoxImage.None)
        {
            var icon = new TextBlock
            {
                Text = image == MessageBoxImage.Error ? "!" : image == MessageBoxImage.Warning ? "!" : "?",
                FontSize = 22,
                FontWeight = FontWeights.Bold,
                Foreground = new SolidColorBrush(image == MessageBoxImage.Error ? Colors.IndianRed : accent),
                Width = 32,
                VerticalAlignment = VerticalAlignment.Top,
                TextAlignment = TextAlignment.Center,
                Margin = new Thickness(0, 1, 12, 0)
            };
            body.Children.Add(icon);
        }
        body.Children.Add(new TextBlock
        {
            Text = message,
            TextWrapping = TextWrapping.Wrap,
            Foreground = new SolidColorBrush(foreground),
            MaxWidth = 560,
            VerticalAlignment = VerticalAlignment.Center
        });
        DockPanel.SetDock(body, Dock.Top);
        layout.Children.Add(body);

        var footer = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 22, 0, 0)
        };
        DockPanel.SetDock(footer, Dock.Bottom);
        layout.Children.Add(footer);

        MessageBoxResult result = defaultResult == MessageBoxResult.None
            ? DefaultFor(buttons)
            : defaultResult;

        void Add(string label, MessageBoxResult value, bool primary)
        {
            var button = new Button
            {
                Content = label,
                Tag = value,
                MinWidth = 86,
                MinHeight = 34,
                Margin = new Thickness(5, 0, 0, 0),
                Padding = new Thickness(14, 6, 14, 6),
                Background = new SolidColorBrush(primary ? accent : Blend(surface, foreground, light ? 0.04 : 0.12)),
                Foreground = new SolidColorBrush(primary && Luminance(accent) > 0.56 ? Colors.Black : foreground),
                BorderThickness = new Thickness(0),
                Cursor = Cursors.Hand,
                IsDefault = primary
            };
            StyleButton(button);
            button.Click += (_, _) =>
            {
                result = value;
                window.DialogResult = true;
            };
            footer.Children.Add(button);
        }

        switch (buttons)
        {
            case MessageBoxButton.OK:
                Add("OK", MessageBoxResult.OK, true);
                break;
            case MessageBoxButton.OKCancel:
                Add("Cancel", MessageBoxResult.Cancel, false);
                Add("OK", MessageBoxResult.OK, true);
                break;
            case MessageBoxButton.YesNo:
                Add("No", MessageBoxResult.No, false);
                Add("Yes", MessageBoxResult.Yes, true);
                break;
            case MessageBoxButton.YesNoCancel:
                Add("Cancel", MessageBoxResult.Cancel, false);
                Add("No", MessageBoxResult.No, false);
                Add("Yes", MessageBoxResult.Yes, true);
                break;
        }

        window.Content = root;
        Apply(window);
        var accepted = window.ShowDialog();
        return accepted == true ? result : DefaultFor(buttons);
    }

    public static MessageBoxResult Show(Window? owner, string message) =>
        Show(owner, message, null, MessageBoxButton.OK, MessageBoxImage.None);

    public static MessageBoxResult Show(string message, string title) =>
        Show(null, message, title, MessageBoxButton.OK, MessageBoxImage.None);

    public static MessageBoxResult Show(string message) =>
        Show(null, message, null, MessageBoxButton.OK, MessageBoxImage.None);

    private static MessageBoxResult DefaultFor(MessageBoxButton buttons) => buttons switch
    {
        MessageBoxButton.YesNo or MessageBoxButton.YesNoCancel => MessageBoxResult.No,
        MessageBoxButton.OKCancel => MessageBoxResult.Cancel,
        _ => MessageBoxResult.OK
    };

    private static void ApplyContextMenu(ContextMenu menu, Window? owner)
    {
        var surface = Solid(owner?.Background) ?? Color.FromRgb(22, 20, 26);
        var foreground = Solid(owner?.Foreground) ?? Color.FromRgb(235, 235, 242);
        var light = Luminance(surface) > 0.58;
        var accent = light ? Color.FromRgb(115, 71, 191) : Color.FromRgb(161, 168, 204);
        var field = light ? Color.FromRgb(248, 248, 250) : Blend(surface, foreground, 0.035);
        var border = light ? Color.FromRgb(215, 213, 224) : Blend(surface, foreground, 0.13);
        menu.Background = new SolidColorBrush(field);
        menu.Foreground = new SolidColorBrush(foreground);
        menu.BorderBrush = new SolidColorBrush(border);
        StyleTree(menu, foreground, accent, field, border);
    }

    private static void StyleTree(DependencyObject node, Color foreground, Color accent, Color field, Color border)
    {
        if (node is Control control)
        {
            if (control.ReadLocalValue(Control.ForegroundProperty) == DependencyProperty.UnsetValue)
                control.Foreground = new SolidColorBrush(foreground);

            switch (control)
            {
                case Button button:
                    if (button.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue)
                        button.Background = new SolidColorBrush(Blend(field, accent, 0.08));
                    if (button.ReadLocalValue(Control.BorderBrushProperty) == DependencyProperty.UnsetValue)
                        button.BorderBrush = Brushes.Transparent;
                    if (button.ReadLocalValue(Control.TemplateProperty) == DependencyProperty.UnsetValue)
                        StyleButton(button);
                    break;
                case TextBox box:
                    if (box.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue)
                        box.Background = new SolidColorBrush(field);
                    if (box.ReadLocalValue(Control.BorderBrushProperty) == DependencyProperty.UnsetValue)
                        box.BorderBrush = new SolidColorBrush(border);
                    box.Padding = box.Padding == new Thickness() ? new Thickness(9, 6, 9, 6) : box.Padding;
                    break;
                case PasswordBox password:
                    if (password.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue)
                        password.Background = new SolidColorBrush(field);
                    if (password.ReadLocalValue(Control.BorderBrushProperty) == DependencyProperty.UnsetValue)
                        password.BorderBrush = new SolidColorBrush(border);
                    password.Padding = password.Padding == new Thickness() ? new Thickness(9, 6, 9, 6) : password.Padding;
                    break;
                case ComboBox combo:
                    if (combo.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue)
                        combo.Background = new SolidColorBrush(field);
                    if (combo.ReadLocalValue(Control.BorderBrushProperty) == DependencyProperty.UnsetValue)
                        combo.BorderBrush = new SolidColorBrush(border);
                    if (combo.ReadLocalValue(Control.TemplateProperty) == DependencyProperty.UnsetValue && !combo.IsEditable)
                        StyleCombo(combo, combo.Background, combo.Foreground, combo.BorderBrush, new SolidColorBrush(Blend(field, accent, .20)));
                    break;
                case ListBox list:
                    if (list.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue)
                        list.Background = Brushes.Transparent;
                    if (list.ReadLocalValue(Control.BorderBrushProperty) == DependencyProperty.UnsetValue)
                        list.BorderBrush = Brushes.Transparent;
                    break;
                case CheckBox check:
                    if (check.ReadLocalValue(Control.TemplateProperty) == DependencyProperty.UnsetValue)
                        StyleSwitch(check, new SolidColorBrush(accent), new SolidColorBrush(field), new SolidColorBrush(foreground));
                    break;
                case Slider slider:
                    if (slider.ReadLocalValue(Control.ForegroundProperty) == DependencyProperty.UnsetValue) slider.Foreground = new SolidColorBrush(accent);
                    if (slider.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue) slider.Background = new SolidColorBrush(border);
                    break;
            }
        }

        if (node is ContextMenu menu)
        {
            menu.Background = new SolidColorBrush(field);
            menu.Foreground = new SolidColorBrush(foreground);
            menu.BorderBrush = new SolidColorBrush(border);
        }

        foreach (var child in LogicalTreeHelper.GetChildren(node).OfType<DependencyObject>())
            StyleTree(child, foreground, accent, field, border);


    }

    private static readonly Lazy<ControlTemplate> ButtonTemplate = new(() => ParseTemplate("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
          <Border x:Name="Surface" CornerRadius="8" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}">
            <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Opacity" Value=".84"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Opacity" Value=".62"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".45"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """));

    private static void StyleButton(Button button)
    {
        button.Template = ButtonTemplate.Value;
        button.HorizontalContentAlignment = HorizontalAlignment.Center;
    }

    // Shared controls retain the application brush objects, so changing theme
    // refreshes already-open settings and dialogs without recreating controls.
    private static ControlTemplate ParseTemplate(string xaml) =>
        (ControlTemplate)System.Windows.Markup.XamlReader.Parse(xaml);

    private static readonly Lazy<ControlTemplate> SwitchTemplate = new(() => ParseTemplate("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="CheckBox">
          <StackPanel Orientation="Horizontal" Background="Transparent">
            <Border x:Name="Rail" Width="38" Height="21" CornerRadius="10.5" Background="{TemplateBinding Background}" BorderBrush="#33888888" BorderThickness="1" VerticalAlignment="Center">
              <Ellipse x:Name="Knob" Width="15" Height="15" HorizontalAlignment="Left" Margin="2,0,2,0" Fill="White" Opacity=".92"/>
            </Border>
            <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
          </StackPanel>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Rail" Property="Background" Value="{Binding BorderBrush, RelativeSource={RelativeSource TemplatedParent}}"/>
              <Setter TargetName="Rail" Property="BorderBrush" Value="Transparent"/>
              <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
              <Setter TargetName="Knob" Property="Opacity" Value="1"/>
            </Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Rail" Property="BorderBrush" Value="{Binding BorderBrush, RelativeSource={RelativeSource TemplatedParent}}"/><Setter TargetName="Rail" Property="BorderThickness" Value="1.5"/></Trigger>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Rail" Property="Opacity" Value=".88"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".42"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """));
    public static void StyleSwitch(CheckBox check, Brush accent, Brush field, Brush foreground)
    {
        check.Template = SwitchTemplate.Value; check.Background = field; check.Foreground = foreground;
        check.BorderBrush = accent; check.Cursor = Cursors.Hand;
    }

    private static readonly Lazy<ControlTemplate> ComboTemplate = new(() => ParseTemplate("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ComboBox">
          <Grid>
            <ToggleButton x:Name="DropToggle" Focusable="False" ClickMode="Press" IsChecked="{Binding IsDropDownOpen,Mode=TwoWay,RelativeSource={RelativeSource TemplatedParent}}" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}">
              <ToggleButton.Template>
                <ControlTemplate TargetType="ToggleButton">
                  <Border x:Name="Box" CornerRadius="7" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">
                    <Grid>
                      <Border Width="18" Height="18" CornerRadius="4" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,5,0" Background="#22888888">
                        <Path Data="M2,4 L5,1 8,4 M2,8 L5,11 8,8" Stroke="{TemplateBinding Foreground}" StrokeThickness="1.35" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                      </Border>
                    </Grid>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="Opacity" Value=".88"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </ToggleButton.Template>
              <ToggleButton.Foreground><Binding Path="Foreground" RelativeSource="{RelativeSource TemplatedParent}"/></ToggleButton.Foreground>
            </ToggleButton>
            <ContentPresenter IsHitTestVisible="False" Margin="10,3,29,3" HorizontalAlignment="Left" VerticalAlignment="Center" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="None">
              <Border Margin="0,4,0,0" CornerRadius="9" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" MinWidth="{TemplateBinding ActualWidth}" MaxHeight="{TemplateBinding MaxDropDownHeight}" Padding="4">
                <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
              </Border>
            </Popup>
          </Grid>
          <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value=".45"/></Trigger></ControlTemplate.Triggers>
        </ControlTemplate>
        """));
    private static readonly Lazy<ControlTemplate> ItemTemplate = new(() => ParseTemplate("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ComboBoxItem">
          <Border x:Name="ItemSurface" CornerRadius="5" Background="Transparent" Padding="8,6"><ContentPresenter/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemSurface" Property="Background" Value="{Binding Background,RelativeSource={RelativeSource TemplatedParent}}"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemSurface" Property="Background" Value="{Binding Background,RelativeSource={RelativeSource TemplatedParent}}"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """));
    public static void StyleCombo(ComboBox combo, Brush field, Brush foreground, Brush border, Brush selected)
    {
        if(combo.IsEditable) return; // editable boxes need PART_EditableTextBox
        combo.Template = ComboTemplate.Value;
        combo.Background = field; combo.Foreground = foreground; combo.BorderBrush = border;
        var style = new Style(typeof(ComboBoxItem));
        style.Setters.Add(new Setter(Control.TemplateProperty, ItemTemplate.Value));
        style.Setters.Add(new Setter(Control.BackgroundProperty, selected));
        style.Setters.Add(new Setter(Control.ForegroundProperty, foreground));
        combo.ItemContainerStyle = style;
    }

    private static readonly Lazy<ControlTemplate> ScrollTemplate = new(() => ParseTemplate("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ScrollBar">
          <Grid Background="Transparent">
            <Track x:Name="PART_Track" Orientation="{TemplateBinding Orientation}" IsDirectionReversed="True" Focusable="False" Minimum="{TemplateBinding Minimum}" Maximum="{TemplateBinding Maximum}" Value="{Binding Value,RelativeSource={RelativeSource TemplatedParent},Mode=TwoWay}" ViewportSize="{TemplateBinding ViewportSize}">
              <Track.DecreaseRepeatButton><RepeatButton x:Name="Before" Command="ScrollBar.PageUpCommand" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.DecreaseRepeatButton>
              <Track.Thumb><Thumb Background="{TemplateBinding Foreground}"><Thumb.Template><ControlTemplate TargetType="Thumb"><Border Margin="1" CornerRadius="3" Background="{TemplateBinding Background}" Opacity=".75"/></ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
              <Track.IncreaseRepeatButton><RepeatButton x:Name="After" Command="ScrollBar.PageDownCommand" Focusable="False"><RepeatButton.Template><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></RepeatButton.Template></RepeatButton></Track.IncreaseRepeatButton>
            </Track>
          </Grid>
          <ControlTemplate.Triggers><Trigger Property="Orientation" Value="Horizontal"><Setter TargetName="PART_Track" Property="IsDirectionReversed" Value="False"/><Setter TargetName="Before" Property="Command" Value="ScrollBar.PageLeftCommand"/><Setter TargetName="After" Property="Command" Value="ScrollBar.PageRightCommand"/></Trigger></ControlTemplate.Triggers>
        </ControlTemplate>
        """));
    public static Style ScrollStyle(Brush brush)
    {
        var style = new Style(typeof(ScrollBar));
        style.Setters.Add(new Setter(Control.TemplateProperty, ScrollTemplate.Value));
        style.Setters.Add(new Setter(Control.ForegroundProperty, brush));
        style.Setters.Add(new Setter(Control.BackgroundProperty, Brushes.Transparent));
        var vertical = new Trigger { Property = ScrollBar.OrientationProperty, Value = Orientation.Vertical };
        vertical.Setters.Add(new Setter(FrameworkElement.WidthProperty, 8.0)); style.Triggers.Add(vertical);
        var horizontal = new Trigger { Property = ScrollBar.OrientationProperty, Value = Orientation.Horizontal };
        horizontal.Setters.Add(new Setter(FrameworkElement.HeightProperty, 8.0)); style.Triggers.Add(horizontal);
        return style;
    }

    private static Color? Solid(Brush? brush) => brush is SolidColorBrush solid ? solid.Color : null;

    private static double Luminance(Color color)
    {
        double Channel(byte value)
        {
            var s = value / 255.0;
            return s <= 0.04045 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4);
        }
        return 0.2126 * Channel(color.R) + 0.7152 * Channel(color.G) + 0.0722 * Channel(color.B);
    }

    private static Color Blend(Color a, Color b, double amount) => Color.FromRgb(
        (byte)Math.Clamp(a.R + (b.R - a.R) * amount, 0, 255),
        (byte)Math.Clamp(a.G + (b.G - a.G) * amount, 0, 255),
        (byte)Math.Clamp(a.B + (b.B - a.B) * amount, 0, 255));
}
