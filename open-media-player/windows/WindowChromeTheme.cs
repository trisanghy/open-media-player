using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Interop;
using System.Windows.Threading;

namespace OpenMediaPlayer;

static class WindowChromeTheme
{
    private const int DwmwaUseImmersiveDarkMode = 20;
    private const int DwmwaBorderColor = 34;
    private const int DwmwaCaptionColor = 35;
    private const int DwmwaTextColor = 36;

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    public static void Install(Application app)
    {
        EventManager.RegisterClassHandler(
            typeof(Window),
            FrameworkElement.LoadedEvent,
            new RoutedEventHandler((sender, _) =>
            {
                if (sender is Window window) Apply(window);
            }));
    }

    public static void Apply(Window window)
    {
        if (!OperatingSystem.IsWindows()) return;

        var handle = new WindowInteropHelper(window).Handle;
        if (handle == IntPtr.Zero)
        {
            // WPF dialogs often call Apply before their HWND exists. Retry after
            // SourceInitialized/Loaded so the native caption receives the same
            // surface color as the client area.
            window.Dispatcher.BeginInvoke(
                DispatcherPriority.Loaded,
                new Action(() => Apply(window)));
            return;
        }

        var fallback = Color.FromRgb(38, 37, 45);
        var surface = (window.Background as SolidColorBrush)?.Color ?? fallback;
        var ink = (window.Foreground as SolidColorBrush)?.Color ?? Color.FromRgb(242, 241, 247);
        bool dark = ((surface.R * 299) + (surface.G * 587) + (surface.B * 114)) < 128000;
        int darkMode = dark ? 1 : 0;
        int caption = ToColorRef(surface);
        int border = ToColorRef(surface);
        int text = ToColorRef(ink);

        Set(handle, DwmwaUseImmersiveDarkMode, ref darkMode);
        Set(handle, DwmwaCaptionColor, ref caption);
        Set(handle, DwmwaBorderColor, ref border);
        Set(handle, DwmwaTextColor, ref text);
    }

    private static void Set(IntPtr hwnd, int attribute, ref int value) =>
        _ = DwmSetWindowAttribute(hwnd, attribute, ref value, sizeof(int));

    private static int ToColorRef(Color color) => color.R | (color.G << 8) | (color.B << 16);
}
