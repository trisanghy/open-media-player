using System;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shell;
using System.Windows.Markup;

namespace OpenMediaPlayer;

static class WindowChromeTheme
{
    private const int DwmwaUseImmersiveDarkMode = 20;
    private const int DwmwaBorderColor = 34;
    private const int DwmwaCaptionColor = 35;
    private const int DwmwaTextColor = 36;
    private static readonly ConditionalWeakTable<Window,State> States = new();
    private sealed class State { public bool ManagedChrome; public bool Waiting; }
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
    private static readonly Lazy<ControlTemplate> CaptionTemplate = new(() => (ControlTemplate)XamlReader.Parse("""
        <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" xmlns:shell="clr-namespace:System.Windows.Shell;assembly=PresentationFramework" TargetType="Window">
          <Grid Background="{TemplateBinding Background}">
            <Grid.RowDefinitions><RowDefinition Height="36"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Grid x:Name="Caption" Background="{TemplateBinding Background}">
              <Grid.Resources>
                <Style TargetType="Button">
                  <Setter Property="Foreground" Value="{Binding Foreground,RelativeSource={RelativeSource AncestorType=Window}}"/><Setter Property="Background" Value="Transparent"/>
                  <Setter Property="Width" Value="43"/><Setter Property="Height" Value="32"/><Setter Property="Margin" Value="0"/><Setter Property="Focusable" Value="False"/>
                  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Background" Value="#33888888"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Opacity" Value=".65"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
                </Style>
              </Grid.Resources>
              <DockPanel Margin="10,0,5,0">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                  <Button x:Name="Minimize" Content="—" FontSize="14" ToolTip="Minimize" AutomationProperties.Name="Minimize" Command="{x:Static SystemCommands.MinimizeWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}"/>
                  <Button x:Name="Maximize" Content="□" FontSize="14" ToolTip="Maximize" AutomationProperties.Name="Maximize" Command="{x:Static SystemCommands.MaximizeWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}"/>
                  <Button x:Name="Restore" Content="❐" FontSize="14" ToolTip="Restore" AutomationProperties.Name="Restore" Visibility="Collapsed" Command="{x:Static SystemCommands.RestoreWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}"/>
                  <Button Content="×" FontSize="18" ToolTip="Close" AutomationProperties.Name="Close" Command="{x:Static SystemCommands.CloseWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}"/>
                </StackPanel>
                <Image Source="{TemplateBinding Icon}" Width="18" Height="18" Margin="3,0,8,0" DockPanel.Dock="Left"/>
                <TextBlock Text="{TemplateBinding Title}" Foreground="{TemplateBinding Foreground}" FontSize="12.5" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
              </DockPanel>
            </Grid>
            <AdornerDecorator x:Name="Client" Grid.Row="1"><ContentPresenter Content="{TemplateBinding Content}" ContentTemplate="{TemplateBinding ContentTemplate}" ContentStringFormat="{TemplateBinding ContentStringFormat}"/></AdornerDecorator>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="WindowState" Value="Maximized"><Setter TargetName="Maximize" Property="Visibility" Value="Collapsed"/><Setter TargetName="Restore" Property="Visibility" Value="Visible"/></Trigger>
            <Trigger Property="ResizeMode" Value="NoResize"><Setter TargetName="Minimize" Property="Visibility" Value="Collapsed"/><Setter TargetName="Maximize" Property="Visibility" Value="Collapsed"/><Setter TargetName="Restore" Property="Visibility" Value="Collapsed"/></Trigger>
            <Trigger Property="ResizeMode" Value="CanMinimize"><Setter TargetName="Maximize" Property="Visibility" Value="Collapsed"/><Setter TargetName="Restore" Property="Visibility" Value="Collapsed"/></Trigger>
            <Trigger Property="WindowStyle" Value="None"><Setter TargetName="Caption" Property="Visibility" Value="Collapsed"/><Setter TargetName="Client" Property="Grid.Row" Value="0"/><Setter TargetName="Client" Property="Grid.RowSpan" Value="2"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """));

    public static void Install(Application app)
    {
        EventManager.RegisterClassHandler(typeof(Window), FrameworkElement.LoadedEvent,
            new RoutedEventHandler((sender, _) => { if (sender is Window window) Apply(window); }));
    }

    public static void Apply(Window window)
    {
        if (!OperatingSystem.IsWindows()) return;
        if (!States.TryGetValue(window,out var state))
        {
            state = new State(); States.Add(window,state);
            // Settings and PiP already have their own client chrome; don't replace it.
            if (window.WindowStyle != WindowStyle.None && WindowChrome.GetWindowChrome(window) == null)
            {
                try
                {
                    window.Template = CaptionTemplate.Value;
                    state.ManagedChrome = true;
                    window.CommandBindings.Add(new CommandBinding(SystemCommands.CloseWindowCommand, (_, _) => SystemCommands.CloseWindow(window)));
                    window.CommandBindings.Add(new CommandBinding(SystemCommands.MinimizeWindowCommand, (_, _) => SystemCommands.MinimizeWindow(window)));
                    window.CommandBindings.Add(new CommandBinding(SystemCommands.MaximizeWindowCommand, (_, _) => SystemCommands.MaximizeWindow(window)));
                    window.CommandBindings.Add(new CommandBinding(SystemCommands.RestoreWindowCommand, (_, _) => SystemCommands.RestoreWindow(window)));
                    void UpdateChrome(){
                        if(window.WindowStyle==WindowStyle.None) WindowChrome.SetWindowChrome(window,null);
                        else WindowChrome.SetWindowChrome(window,new WindowChrome{CaptionHeight=36,ResizeBorderThickness=window.ResizeMode==ResizeMode.NoResize?new Thickness(0):new Thickness(6),GlassFrameThickness=new Thickness(0),CornerRadius=new CornerRadius(0),UseAeroCaptionButtons=false});
                    }
                    UpdateChrome();
                    var descriptor = DependencyPropertyDescriptor.FromProperty(Window.WindowStyleProperty, typeof(Window));
                    EventHandler changed = (_, _) => { UpdateChrome(); Apply(window); };
                    descriptor.AddValueChanged(window,changed);
                    window.Closed += (_, _) => descriptor.RemoveValueChanged(window,changed);
                }
                catch (Exception) { state.ManagedChrome=false; window.ClearValue(Control.TemplateProperty); WindowChrome.SetWindowChrome(window,null); }
            }
            window.Activated += (_, _) => Apply(window);
        }
        var handle = new WindowInteropHelper(window).Handle;
        if (handle == IntPtr.Zero)
        {
            if (!state.Waiting)
            {
                state.Waiting = true;
                window.SourceInitialized += (_, _) => { state.Waiting=false; Apply(window); };
            }
            return;
        }
        var surface = (window.Background as SolidColorBrush)?.Color ?? Color.FromRgb(38,37,45);
        var ink = (window.Foreground as SolidColorBrush)?.Color ?? Color.FromRgb(242,241,247);
        int dark = (surface.R*299+surface.G*587+surface.B*114)<128000?1:0;
        int caption = ToColorRef(surface), border = caption, text = ToColorRef(ink);
        if (DwmSetWindowAttribute(handle,DwmwaUseImmersiveDarkMode,ref dark,sizeof(int))!=0)
            _ = DwmSetWindowAttribute(handle,19,ref dark,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaCaptionColor,ref caption,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaBorderColor,ref border,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaTextColor,ref text,sizeof(int));
    }
    private static int ToColorRef(Color color) => color.R | (color.G << 8) | (color.B << 16);
}
