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
    private const int DwmwaWindowCornerPreference = 33;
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
            <Grid.RowDefinitions><RowDefinition Height="32"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Grid x:Name="Caption" Background="Transparent">
              <Grid.Resources>
                <Style x:Key="CaptionBtn" TargetType="Button">
                  <Setter Property="Foreground" Value="{Binding Foreground,RelativeSource={RelativeSource AncestorType=Window}}"/>
                  <Setter Property="Background" Value="Transparent"/>
                  <Setter Property="Width" Value="44"/><Setter Property="Height" Value="30"/><Setter Property="Margin" Value="0"/>
                  <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
                  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="5" Margin="1,2"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Background" Value="#24888888"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Opacity" Value=".62"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
                </Style>
                <Style x:Key="CloseBtn" TargetType="Button" BasedOn="{StaticResource CaptionBtn}">
                  <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Surface" Background="{TemplateBinding Background}" CornerRadius="5" Margin="1,2,3,2"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Background" Value="#DDE81123"/><Setter Property="Foreground" Value="White"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Background" Value="#B5E81123"/><Setter Property="Foreground" Value="White"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
                </Style>
              </Grid.Resources>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center" Margin="12,0,0,0" IsHitTestVisible="False">
                <Image Source="{TemplateBinding Icon}" Width="15" Height="15" Opacity=".88"/>
              </StackPanel>
              <TextBlock Text="{TemplateBinding Title}" Foreground="{TemplateBinding Foreground}" Opacity=".78" FontSize="12" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="140,0" TextTrimming="CharacterEllipsis" IsHitTestVisible="False"/>
              <StackPanel HorizontalAlignment="Right" Orientation="Horizontal" shell:WindowChrome.IsHitTestVisibleInChrome="True">
                <Button x:Name="Minimize" Style="{StaticResource CaptionBtn}" ToolTip="Minimize" AutomationProperties.Name="Minimize" Command="{x:Static SystemCommands.MinimizeWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}">
                  <Path Data="M0,5 H10" Stroke="{Binding Foreground,RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Width="10" Height="10" Stretch="None"/>
                </Button>
                <Button x:Name="Maximize" Style="{StaticResource CaptionBtn}" ToolTip="Maximize" AutomationProperties.Name="Maximize" Command="{x:Static SystemCommands.MaximizeWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}">
                  <Path Data="M0.5,0.5 H9.5 V9.5 H0.5 Z" Stroke="{Binding Foreground,RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15" Width="10" Height="10" Stretch="None"/>
                </Button>
                <Button x:Name="Restore" Style="{StaticResource CaptionBtn}" ToolTip="Restore" AutomationProperties.Name="Restore" Visibility="Collapsed" Command="{x:Static SystemCommands.RestoreWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}">
                  <Path Data="M2.5,0.5 H9.5 V7.5 M0.5,2.5 H7.5 V9.5 H0.5 Z" Stroke="{Binding Foreground,RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.15" Width="10" Height="10" Stretch="None"/>
                </Button>
                <Button Style="{StaticResource CloseBtn}" ToolTip="Close" AutomationProperties.Name="Close" Command="{x:Static SystemCommands.CloseWindowCommand}" CommandTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}">
                  <Path Data="M1,1 L9,9 M9,1 L1,9" Stroke="{Binding Foreground,RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Width="10" Height="10" Stretch="None"/>
                </Button>
              </StackPanel>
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
                        else WindowChrome.SetWindowChrome(window,new WindowChrome{CaptionHeight=32,ResizeBorderThickness=window.ResizeMode==ResizeMode.NoResize?new Thickness(0):new Thickness(6),GlassFrameThickness=new Thickness(0),CornerRadius=new CornerRadius(0),UseAeroCaptionButtons=false});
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
        var surface = (window.Background as SolidColorBrush)?.Color ?? Color.FromRgb(22,20,26);
        var ink = (window.Foreground as SolidColorBrush)?.Color ?? Color.FromRgb(235,235,242);
        int dark = (surface.R*299+surface.G*587+surface.B*114)<128000?1:0;
        int caption = ToColorRef(surface), border = caption, text = ToColorRef(ink);
        int rounded = window.WindowState == WindowState.Maximized ? 1 : 2; // DWMWCP_DONOTROUND (1) when maximized, DWMWCP_ROUND (2) when windowed on Win11
        if (DwmSetWindowAttribute(handle,DwmwaUseImmersiveDarkMode,ref dark,sizeof(int))!=0)
            _ = DwmSetWindowAttribute(handle,19,ref dark,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaWindowCornerPreference,ref rounded,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaCaptionColor,ref caption,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaBorderColor,ref border,sizeof(int));
        _ = DwmSetWindowAttribute(handle,DwmwaTextColor,ref text,sizeof(int));
    }
    private static int ToColorRef(Color color) => color.R | (color.G << 8) | (color.B << 16);
}
