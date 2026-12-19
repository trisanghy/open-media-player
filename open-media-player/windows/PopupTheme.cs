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

    public static void Install(Application app)
    {
        if (installed) return;
        installed = true;
        EventManager.RegisterClassHandler(
            typeof(Window),
            FrameworkElement.LoadedEvent,
            new RoutedEventHandler((sender, _) =>
            {
                if (sender is Window window) Apply(window);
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

    public static void Apply(Window window)
    {
        var surface = Solid(window.Background) ?? Color.FromRgb(22, 20, 26);
        var foreground = Solid(window.Foreground) ?? Color.FromRgb(235, 235, 242);
        var light = Luminance(surface) > 0.58;
        var accent = light ? Color.FromRgb(115, 71, 191) : Color.FromRgb(161, 168, 204);
        var field = light ? Color.FromRgb(248, 248, 250) : Blend(surface, foreground, 0.035);
        var border = light ? Color.FromRgb(215, 213, 224) : Blend(surface, foreground, 0.13);

        window.FontFamily ??= new FontFamily("Segoe UI");
        if (window.FontSize <= 0) window.FontSize = 13;
        window.Background = new SolidColorBrush(surface);
        window.Foreground = new SolidColorBrush(foreground);
        if (window.Content is DependencyObject content)
            StyleTree(content, foreground, accent, field, border);

        WindowChromeTheme.Apply(window);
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
        if (node is TextBlock text && text.ReadLocalValue(TextBlock.ForegroundProperty) == DependencyProperty.UnsetValue)
            text.Foreground = new SolidColorBrush(foreground);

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
                    break;
                case ListBox list:
                    if (list.ReadLocalValue(Control.BackgroundProperty) == DependencyProperty.UnsetValue)
                        list.Background = Brushes.Transparent;
                    if (list.ReadLocalValue(Control.BorderBrushProperty) == DependencyProperty.UnsetValue)
                        list.BorderBrush = Brushes.Transparent;
                    break;
                case CheckBox check:
                    check.Resources[SystemColors.HighlightBrushKey] = new SolidColorBrush(accent);
                    check.Resources[SystemColors.ControlTextBrushKey] = new SolidColorBrush(foreground);
                    break;
                case Slider slider:
                    slider.Foreground = new SolidColorBrush(accent);
                    slider.Background = new SolidColorBrush(border);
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

        if (node is Visual)
        {
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
                StyleTree(VisualTreeHelper.GetChild(node, i), foreground, accent, field, border);
        }
    }

    private static void StyleButton(Button button)
    {
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(9));
        border.SetBinding(Border.BackgroundProperty, new Binding("Background")
        {
            RelativeSource = new RelativeSource(RelativeSourceMode.TemplatedParent)
        });
        border.SetBinding(Border.PaddingProperty, new Binding("Padding")
        {
            RelativeSource = new RelativeSource(RelativeSourceMode.TemplatedParent)
        });

        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetBinding(ContentPresenter.ContentProperty, new Binding("Content")
        {
            RelativeSource = new RelativeSource(RelativeSourceMode.TemplatedParent)
        });
        content.SetBinding(ContentPresenter.ContentTemplateProperty, new Binding("ContentTemplate")
        {
            RelativeSource = new RelativeSource(RelativeSourceMode.TemplatedParent)
        });
        content.SetBinding(ContentPresenter.HorizontalAlignmentProperty, new Binding("HorizontalContentAlignment")
        {
            RelativeSource = new RelativeSource(RelativeSourceMode.TemplatedParent)
        });
        content.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);

        var template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        var hover = new Trigger { Property = UIElement.IsMouseOverProperty, Value = true };
        hover.Setters.Add(new Setter(UIElement.OpacityProperty, 0.82));
        template.Triggers.Add(hover);
        var pressed = new Trigger { Property = ButtonBase.IsPressedProperty, Value = true };
        pressed.Setters.Add(new Setter(UIElement.OpacityProperty, 0.62));
        template.Triggers.Add(pressed);
        var disabled = new Trigger { Property = UIElement.IsEnabledProperty, Value = false };
        disabled.Setters.Add(new Setter(UIElement.OpacityProperty, 0.45));
        template.Triggers.Add(disabled);
        button.Template = template;
        button.HorizontalContentAlignment = HorizontalAlignment.Center;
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
