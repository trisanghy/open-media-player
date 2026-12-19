using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace OpenMediaPlayer;

sealed partial class MainWindow
{
    readonly DispatcherTimer preciseWheelIdle = new() { Interval = TimeSpan.FromMilliseconds(140) };
    double preciseWheelY;
    static bool IsDiscreteWheel(int delta) => (Keyboard.Modifiers & ModifierKeys.Control) != 0 || (delta != 0 && delta % 120 == 0);

    static bool IsGestureControl(DependencyObject? node)
    {
        for (int i = 0; node != null && i < 40; i++)
        {
            if(node is ButtonBase or Slider or ScrollBar or ComboBox or TextBoxBase or PasswordBox or MenuItem or ListBoxItem) return true;
            node = node is Visual || node is System.Windows.Media.Media3D.Visual3D
                ? VisualTreeHelper.GetParent(node) : LogicalTreeHelper.GetParent(node);
        }
        return false;
    }

    void CompleteVerticalGesture(double dy)
    {
        if (!prefs.MediaGestures || browserOpen || current == null || pipWindow != null) return;
        CancelSwipe(); bool full = fullscreen || photoFocus || videoFocus;
        if (dy < 0 && !full) FullScreen();
        else if (dy > 0 && full) FullScreen();
        else if (dy > 0) ChangeSection(current.Kind);
    }

    void ZoomPhotoAt(double zoom, Point pointer)
    {
        double old = photoScale.ScaleX, next = Math.Clamp(zoom, 1, 10);
        if (Math.Abs(next - old) < .0001) return;
        // Translate relative to the actual image center rather than assuming
        // the entire screen is filled by the source aspect ratio.
        Point center;
        try { center = image.TranslatePoint(new Point(image.ActualWidth / 2, image.ActualHeight / 2), screen); }
        catch (InvalidOperationException) { center = new Point(screen.ActualWidth / 2 + photoPan.X, screen.ActualHeight / 2 + photoPan.Y); }
        double ratio = next / Math.Max(1, old);
        photoScale.ScaleX = photoScale.ScaleY = next;
        if (next == 1) { photoPan.X = photoPan.Y = 0; return; }
        PanPhoto((pointer.X - center.X) * (1 - ratio), (pointer.Y - center.Y) * (1 - ratio));
    }

    void PanPhotoAtEdge(double dx, double dy)
    {
        if (swipeSurface != null && !swipeRunning) { if (prefs.HorizontalSwipe) DragSwipe(dx); return; }
        double before = photoPan.X;
        PanPhoto(dx, dy);
        double remaining = dx - (photoPan.X - before);
        if (prefs.HorizontalSwipe && Math.Abs(dx) > Math.Abs(dy) * 1.3 && Math.Abs(remaining) > .5)
            DragSwipe(remaining);
    }

    void ConfigureLibraryDensityGestures()
    {
        entries.PreviewMouseWheel += (_, e) =>
        {
            if (!gridMedia || !browserOpen || (Keyboard.Modifiers & ModifierKeys.Control) == 0) return;
            StepLibraryDensity(e.Delta > 0 ? 1 : -1);
            e.Handled = true;
        };
        double pinch = 1;
        entries.IsManipulationEnabled = true;
        entries.ManipulationStarting += (_, e) =>
        {
            if (!prefs.MediaGestures || !gridMedia || !browserOpen) { e.Cancel(); return; }
            pinch = 1; e.ManipulationContainer = entries; e.Mode = ManipulationModes.Scale;
        };
        entries.ManipulationDelta += (_, e) =>
        {
            double scale = (Math.Abs(e.DeltaManipulation.Scale.X) + Math.Abs(e.DeltaManipulation.Scale.Y)) / 2;
            if (Math.Abs(scale - 1) < .004) return;
            pinch *= scale;
            if (pinch > 1.17 || pinch < .85) { StepLibraryDensity(pinch > 1 ? 1 : -1); pinch = 1; }
            e.Handled = true;
        };
        entries.ManipulationCompleted += (_, _) => pinch = 1;
    }

    void StepLibraryDensity(int direction)
    {
        double next = Math.Clamp(prefs.LibraryCardDensity + direction * 20, 110, 250);
        if (Math.Abs(next - prefs.LibraryCardDensity) < 1) return;
        prefs.LibraryCardDensity = next; prefs.Save();
        // Resize existing cards, preserving selection/scroll anchor.
        double width = LibraryCardWidth();
        foreach (var card in entries.Items.OfType<ListBoxItem>())
        {
            card.Width = width;
            if (card.Content is Border border && border.Child is StackPanel stack && stack.Children.Count > 0 && stack.Children[0] is Grid visual)
                visual.Height = Math.Max(84, width * .75);
        }
    }

    void ConfigurePiPGestures(Window win, Grid overlay)
    {
        void Resize(double factor)
        {
            if (!double.IsFinite(factor) || factor <= 0) return;
            var work = SystemParameters.WorkArea;
            double ratio = win.Height / Math.Max(1, win.Width);
            double width = Math.Clamp(win.Width * factor, win.MinWidth, Math.Max(win.MinWidth, Math.Min(work.Width * .85, work.Height * .85 / ratio)));
            win.Width = width; win.Height = Math.Max(win.MinHeight, width * ratio);
        }
        overlay.PreviewMouseWheel += (_, e) =>
        {
            if ((Keyboard.Modifiers & ModifierKeys.Control) == 0 || IsGestureControl(e.OriginalSource as DependencyObject)) return;
            Resize(Math.Pow(1.10, e.Delta / 120.0)); e.Handled = true;
        };
        overlay.IsManipulationEnabled = true;
        overlay.ManipulationStarting += (_, e) =>
        {
            if (!prefs.MediaGestures || IsGestureControl(e.OriginalSource as DependencyObject)) { e.Cancel(); return; }
            e.ManipulationContainer = overlay; e.Mode = ManipulationModes.Scale | ManipulationModes.Translate;
        };
        overlay.ManipulationDelta += (_, e) =>
        {
            var d = e.DeltaManipulation;
            double scale = (Math.Abs(d.Scale.X) + Math.Abs(d.Scale.Y)) / 2;
            if (Math.Abs(scale - 1) > .004) Resize(scale);
            else { win.Left += d.Translation.X; win.Top += d.Translation.Y; }
            e.Handled = true;
        };
    }

    DispatcherTimer? combinedQuickTimer;
    int combinedQuickCount;
    long combinedQuickGeneration;
    void ResetCombinedQuick()
    {
        combinedQuickTimer?.Stop(); combinedQuickCount = 0;
    }
    void CombinedQuickClick()
    {
        if (closing || current == null) return;
        if (combinedQuickTimer == null)
        {
            combinedQuickTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(320) };
            combinedQuickTimer.Tick += (_, _) =>
            {
                int count = combinedQuickCount; long generation = combinedQuickGeneration;
                ResetCombinedQuick();
                if (closing || current == null || generation != playbackGeneration) return;
                if (count >= 3) Previous(); else if (count == 2) Next(); else if (count == 1) Toggle();
            };
        }
        if (combinedQuickCount == 0) combinedQuickGeneration = playbackGeneration;
        combinedQuickCount++;
        combinedQuickTimer.Stop(); combinedQuickTimer.Start();
    }

    DispatcherTimer? videoClickTimer;
    long videoClickGeneration;
    void VideoMouseClick(int count)
    {
        if (count >= 2) { videoClickTimer?.Stop(); ToggleVideoFullscreen(); return; }
        if (videoClickTimer == null)
        {
            videoClickTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(WindowsDoubleClickTime()) };
            videoClickTimer.Tick += (_, _) =>
            {
                videoClickTimer.Stop();
                if (!closing && currentMode == "video" && playbackGeneration == videoClickGeneration) Toggle();
            };
        }
        videoClickGeneration = playbackGeneration; videoClickTimer.Stop(); videoClickTimer.Start();
    }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    static extern uint GetDoubleClickTime();
    static double WindowsDoubleClickTime() => Math.Clamp((double)GetDoubleClickTime(), 150, 1500);
}
