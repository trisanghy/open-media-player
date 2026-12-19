using System;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;

namespace OpenMediaPlayer;

internal record ShortcutAction(string Id,string English,string Vietnamese,Key Key,ModifierKeys Modifiers=ModifierKeys.None);
internal static class ShortcutPolicy
{
    public static readonly ShortcutAction[] Actions={
        new("play","Play / pause or slideshow","Phát / tạm dừng hoặc trình chiếu",Key.Space),
        new("fullscreen","Fullscreen","Toàn màn hình",Key.F),
        new("reset","Reset photo/video view","Đặt lại khung ảnh/video",Key.D0),
        new("back","Seek back / previous photo","Tua lùi / ảnh trước",Key.Left),
        new("forward","Seek forward / next photo","Tua tới / ảnh sau",Key.Right),
        new("up","Volume up / navigate up","Tăng âm lượng / lên",Key.Up),
        new("down","Volume down / navigate down","Giảm âm lượng / xuống",Key.Down),
        new("sectionback","Previous section","Mục trước",Key.Left,ModifierKeys.Alt),
        new("sectionnext","Next section","Mục sau",Key.Right,ModifierKeys.Alt),
        new("open","Open media","Mở nội dung",Key.O,ModifierKeys.Control)
    };
    public static string Chord(Key key,ModifierKeys mods)=>((int)mods)+":"+key;
    static bool Allowed(Key key,ModifierKeys mods)=> (mods&ModifierKeys.Windows)==0 &&
        ((key>=Key.A&&key<=Key.Z)||(key>=Key.D0&&key<=Key.D9)||(key>=Key.F1&&key<=Key.F12)||
         key is Key.Space or Key.Left or Key.Right or Key.Up or Key.Down or Key.Home or Key.End or Key.PageUp or Key.PageDown)
        && !(mods==ModifierKeys.Alt&&key==Key.F4);
    static string Effective(Dictionary<string,string> settings,ShortcutAction action)
    {
        if(settings.TryGetValue(action.Id,out var chord)&&TryRead(chord,out var key,out var mods)&&Allowed(key,mods))return chord;
        return Chord(action.Key,action.Modifiers);
    }
    static bool TryRead(string chord,out Key key,out ModifierKeys mods)
    {
        key=Key.None;mods=ModifierKeys.None;var parts=chord.Split(':');
        if(parts.Length!=2||!int.TryParse(parts[0],out int n)||n<0||n>7||!Enum.TryParse(parts[1],out key))return false;
        mods=(ModifierKeys)n;return true;
    }
    public static string Display(Dictionary<string,string> settings,ShortcutAction action)
    {
        TryRead(Effective(settings,action),out var key,out var mods);
        return (mods.HasFlag(ModifierKeys.Control)?"Ctrl + ":"")+(mods.HasFlag(ModifierKeys.Shift)?"Shift + ":"")+
            (mods.HasFlag(ModifierKeys.Alt)?"Alt + ":"")+(key>=Key.D0&&key<=Key.D9?((int)key-(int)Key.D0).ToString():key.ToString());
    }
    public static bool Assign(Dictionary<string,string> settings,ShortcutAction action,Key key,ModifierKeys mods)
    {
        if(!Allowed(key,mods))return false;
        string chord=Chord(key,mods);
        if(Actions.Any(a=>a.Id!=action.Id&&Effective(settings,a)==chord))return false;
        if(chord==Chord(action.Key,action.Modifiers))settings.Remove(action.Id);else settings[action.Id]=chord;
        return true;
    }
    public static bool Translate(Dictionary<string,string> settings,ref Key key,ref ModifierKeys mods)
    {
        var chord=Chord(key,mods);
        var action=Actions.FirstOrDefault(a=>Effective(settings,a)==chord);
        if(action!=null){key=action.Key;mods=action.Modifiers;return true;}
        if(Actions.Any(a=>Chord(a.Key,a.Modifiers)==chord))return false;
        // Alt+up/down remain aliases unless explicitly reassigned.
        if(mods==ModifierKeys.Alt&&(key==Key.Up||key==Key.Down))
            return !settings.ContainsKey(key==Key.Up?"sectionback":"sectionnext");
        return true;
    }
}

internal static class OrderPolicy
{
    public static bool Move(List<Entry> rows,string from,string to,bool after)
    {
        int a=rows.FindIndex(e=>e.Location==from),b=rows.FindIndex(e=>e.Location==to);
        if(a<0||b<0||a==b)return false;
        var item=rows[a];rows.RemoveAt(a);if(a<b)b--;if(after)b++;
        if(a==b){rows.Insert(a,item);return false;}rows.Insert(b,item);return true;
    }
    public static int Pair<T>(List<T> rows,int index,Func<T,bool> portrait)
    {
        if(index<0||index>=rows.Count||!portrait(rows[index]))return 1;
        int companion=rows.FindIndex(index+1,x=>portrait(x));
        if(companion<0)return 1;
        var item=rows[companion];rows.RemoveAt(companion);rows.Insert(index+1,item);return 2;
    }
}

sealed partial class MainWindow
{
    void CaptureShortcut(Window owner,ShortcutAction action)
    {
        var win=new Window{Owner=owner,Title=L("Change shortcut","Đổi phím tắt"),Width=400,SizeToContent=SizeToContent.Height,
            WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=surface,Foreground=ink,ShowInTaskbar=false};
        var note=new TextBlock{Text=L("Press a new key combination. Escape cancels.","Nhấn tổ hợp phím mới. Esc để hủy."),TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,0,0,12)};
        var pane=new StackPanel{Margin=new Thickness(18)};pane.Children.Add(note);
        var reset=B(L("Restore this shortcut","Khôi phục phím này"),()=>{
            if(ShortcutPolicy.Assign(prefs.ShortcutOverrides,action,action.Key,action.Modifiers)){prefs.Save();win.Close();}
            else note.Text=L("The default is used by another shortcut.","Một phím tắt khác đang dùng tổ hợp mặc định.");
        });pane.Children.Add(reset);pane.Children.Add(B(L("Cancel","Hủy"),()=>win.Close()));win.Content=pane;
        win.PreviewKeyDown+=(_,e)=>{
            var key=e.Key==Key.System?e.SystemKey:e.Key;e.Handled=true;
            if(key==Key.Escape){win.Close();return;}
            if(key is Key.LeftCtrl or Key.RightCtrl or Key.LeftAlt or Key.RightAlt or Key.LeftShift or Key.RightShift or Key.LWin or Key.RWin)return;
            if(!ShortcutPolicy.Assign(prefs.ShortcutOverrides,action,key,Keyboard.Modifiers)){
                note.Text=L("Reserved, unsupported or already assigned. Try another combination.","Tổ hợp bị dành riêng, chưa hỗ trợ hoặc đã dùng. Hãy thử tổ hợp khác.");return;}
            prefs.Save();win.Close();
        };
        PopupTheme.Apply(win);win.ShowDialog();
    }

    void EnableEntryReorder(ListBox list,Action<string,string,bool> move,bool tagged=false)
    {
        var format="OpenMediaPlayer.InternalOrder."+Guid.NewGuid().ToString("N");
        Point start=default;string? source=null;
        ListBoxItem? Row(object? src)=>src is DependencyObject node?ItemsControl.ContainerFromElement(list,node) as ListBoxItem:null;
        Entry? Item(ListBoxItem? row)=>(tagged?row?.Tag:row?.Content) as Entry;
        list.AllowDrop=true;
        list.PreviewMouseLeftButtonDown+=(_,e)=>{start=e.GetPosition(list);source=e.ClickCount==1?Item(Row(e.OriginalSource))?.Location:null;};
        list.PreviewMouseLeftButtonUp+=(_,_)=>source=null;
        list.PreviewMouseMove+=(_,e)=>{
            if(source==null||e.LeftButton!=MouseButtonState.Pressed){source=null;return;}
            var pos=e.GetPosition(list);
            if(Math.Abs(pos.X-start.X)<SystemParameters.MinimumHorizontalDragDistance&&Math.Abs(pos.Y-start.Y)<SystemParameters.MinimumVerticalDragDistance)return;
            string from=source;source=null;DragDrop.DoDragDrop(list,new DataObject(format,from),DragDropEffects.Move);
        };
        list.PreviewDragOver+=(_,e)=>{
            if(!e.Data.GetDataPresent(format))return;
            e.Effects=Item(Row(e.OriginalSource))!=null?DragDropEffects.Move:DragDropEffects.None;e.Handled=true;
        };
        list.PreviewDrop+=(_,e)=>{
            if(!e.Data.GetDataPresent(format))return;e.Handled=true;
            var row=Row(e.OriginalSource);var target=Item(row);
            if(row!=null&&target!=null&&e.Data.GetData(format) is string from)move(from,target.Location,e.GetPosition(row).Y>=row.ActualHeight/2);
        };
        list.ToolTip=L("Drag a row to change playback order.","Kéo thả một hàng để đổi thứ tự phát.");
    }

    List<Entry> slideRows=new();readonly Dictionary<string,bool> slidePortraits=new();
    readonly Dictionary<int,int> slideFrames=new();
    int slideIndex,slideSpan=1;
    BitmapSource? slideOriginal;
    string? slideOriginalLocation;
    void InitializeSlideshow()
    {
        if(current==null)return;
        slideRows=NavigationList().Where(e=>e.Kind=="Photos"&&e.Uri.IsFile&&File.Exists(e.Uri.LocalPath)).DistinctBy(e=>e.Location).ToList();
        if(!slideRows.Any(e=>e.Location==current.Location))slideRows.Insert(0,current);
        if(prefs.SlideshowShuffle){slideRows=slideRows.OrderBy(_=>Random.Shared.Next()).ToList();slideRows.RemoveAll(x=>x.Location==current.Location);slideRows.Insert(0,current);}
        slideIndex=Math.Max(0,slideRows.FindIndex(e=>e.Location==current.Location));slideFrames.Clear();slidePortraits.Clear();slideSpan=1;
    }
    bool IsSlidePortrait(Entry item)
    {
        if(slidePortraits.TryGetValue(item.Location,out bool value))return value;
        try{using var file=File.OpenRead(item.Uri.LocalPath);var decoder=BitmapDecoder.Create(file,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);var f=decoder.Frames[0];value=f.PixelWidth<f.PixelHeight;}catch{value=false;}
        slidePortraits[item.Location]=value;return value;
    }
    static BitmapSource ReadSlide(Entry item)
    {
        using var file=File.OpenRead(item.Uri.LocalPath);
        var b=new BitmapImage();b.BeginInit();b.CacheOption=BitmapCacheOption.OnLoad;b.DecodePixelWidth=1920;b.StreamSource=file;b.EndInit();b.Freeze();return b;
    }
    void RenderSlideshowFrame(bool transition)
    {
        if(current?.Kind!="Photos"||slideIndex<0||slideIndex>=slideRows.Count)return;
        if(slideRows[slideIndex].Location!=current.Location)InitializeSlideshow();
        if(!slideFrames.TryGetValue(slideIndex,out slideSpan)){
            slideSpan=prefs.SlideshowPairPortraits?OrderPolicy.Pair(slideRows,slideIndex,IsSlidePortrait):1;slideFrames[slideIndex]=slideSpan;
        }
        try{
            if(slideOriginalLocation!=current.Location||slideOriginal==null){slideOriginal=image.Source as BitmapSource;slideOriginalLocation=current.Location;}
            var first=ReadSlide(slideRows[slideIndex]);var second=slideSpan==2?ReadSlide(slideRows[slideIndex+1]):null;
            var bg=new SolidColorBrush(ParseSlideColor(prefs.SlideshowBackground));var visual=new DrawingVisual();
            double ratio=screen.ActualHeight>0?screen.ActualWidth/screen.ActualHeight:16.0/9;
            int width=1920,height=(int)Math.Clamp(1920/Math.Clamp(ratio,.5,4),480,2160);
            using(var dc=visual.RenderOpen()){
                dc.DrawRectangle(bg,null,new Rect(0,0,width,height));
                void Draw(BitmapSource bitmap,double x,double w){
                    var scale=Math.Min(w/bitmap.PixelWidth,(height-24.0)/bitmap.PixelHeight);
                    double bw=bitmap.PixelWidth*scale,bh=bitmap.PixelHeight*scale;
                    var rect=new Rect(x+(w-bw)/2,(height-bh)/2,bw,bh);
                    double r=Math.Clamp(prefs.SlideshowCornerRadius,0,32)*1.5;
                    dc.PushClip(new RectangleGeometry(rect,r,r));dc.DrawImage(bitmap,rect);dc.Pop();
                }
                if(second==null)Draw(first,12,width-24);else{Draw(first,12,width/2-18);Draw(second,width/2+6,width/2-18);}
            }
            var b=new RenderTargetBitmap(width,height,96,96,PixelFormats.Pbgra32);b.Render(visual);b.Freeze();image.Source=b;
            if(!transition||!EffectsEnabled)return;
            var effect=prefs.SlideshowEffect;if(effect=="random")effect=new[]{"fade","slide","zoom"}[Random.Shared.Next(3)];
            var duration=TimeSpan.FromSeconds(Math.Clamp(prefs.SlideshowTransitionSeconds,.2,1.5));
            if(effect=="fade")image.BeginAnimation(UIElement.OpacityProperty,new DoubleAnimation(.15,1,duration){FillBehavior=FillBehavior.Stop});
            if(effect=="slide")photoPan.BeginAnimation(TranslateTransform.XProperty,new DoubleAnimation(Math.Min(160,screen.ActualWidth*.22),0,duration){FillBehavior=FillBehavior.Stop});
            if(effect=="zoom"){var a=new DoubleAnimation(.92,1,duration){FillBehavior=FillBehavior.Stop};photoScale.BeginAnimation(ScaleTransform.ScaleXProperty,a);photoScale.BeginAnimation(ScaleTransform.ScaleYProperty,a);}
        }catch(Exception ex){status.Text=ex.Message;}
    }
    int SlideshowTarget(int direction)
    {
        if(slideRows.Count==0)return -1;
        int next=direction>0?slideIndex+Math.Max(1,slideSpan):slideFrames.Keys.Where(i=>i<slideIndex).DefaultIfEmpty(slideIndex>0?slideIndex-1:-1).Max();
        if(next>=slideRows.Count||next<0){
            if(!prefs.SlideshowLoop)return -1;
            next=direction>0?0:slideFrames.Keys.Where(i=>i!=slideIndex).DefaultIfEmpty(slideRows.Count-1).Max();
        }
        return next;
    }
    void StepSlideshow(int direction)
    {
        if(current?.Kind!="Photos"){StopSlideshow();return;}
        if(slideRows.Count==0||slideIndex>=slideRows.Count||slideRows[slideIndex].Location!=current.Location)InitializeSlideshow();
        if(slideRows.Count==0){StopSlideshow();return;}
        int next=SlideshowTarget(direction);
        if(next<0){if(direction>0)StopSlideshow();return;}
        if(next==slideIndex)return;
        slideIndex=next;slideOriginal=null;slideOriginalLocation=null;
        Play(slideRows[slideIndex]);RenderSlideshowFrame(true);
    }
    void ClearSlideshowFrame()
    {
        bool hadFrame=slideOriginal!=null;
        if(hadFrame&&current?.Location==slideOriginalLocation)image.Source=slideOriginal;
        slideOriginal=null;slideOriginalLocation=null;slideRows.Clear();slideFrames.Clear();slidePortraits.Clear();
        if(!hadFrame)return;
        image.BeginAnimation(UIElement.OpacityProperty,null);photoPan.BeginAnimation(TranslateTransform.XProperty,null);
        photoScale.BeginAnimation(ScaleTransform.ScaleXProperty,null);photoScale.BeginAnimation(ScaleTransform.ScaleYProperty,null);
    }
    static Color ParseSlideColor(string value)
    {
        try{if(value.Length==7&&value[0]=='#'&&System.Text.RegularExpressions.Regex.IsMatch(value,@"^#[0-9a-fA-F]{6}$"))return (Color)ColorConverter.ConvertFromString(value);}catch{}
        return Color.FromRgb(16,16,20);
    }
    void EditSlideshowBackground(Window owner)
    {
        var win=new Window{Owner=owner,Title=L("Slideshow background","Màu nền trình chiếu"),Width=340,SizeToContent=SizeToContent.Height,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=surface,Foreground=ink};
        var pane=new StackPanel{Margin=new Thickness(16)};var input=new TextBox{Text=prefs.SlideshowBackground,Margin=new Thickness(0,0,0,8)};
        var note=new TextBlock{Text=L("Enter a hex color, e.g. #101014","Nhập màu HEX, ví dụ #101014"),TextWrapping=TextWrapping.Wrap};pane.Children.Add(note);pane.Children.Add(input);
        pane.Children.Add(B(L("Apply","Áp dụng"),()=>{if(!System.Text.RegularExpressions.Regex.IsMatch(input.Text.Trim(),@"^#[0-9a-fA-F]{6}$")){note.Text=L("Use six hexadecimal digits.","Dùng sáu ký tự HEX.");return;}prefs.SlideshowBackground=input.Text.Trim();prefs.Save();win.Close();}));
        pane.Children.Add(B(L("Cancel","Hủy"),()=>win.Close()));win.Content=pane;PopupTheme.Apply(win);win.ShowDialog();
    }
}
internal static class WindowsParityTests
{
    public static void Run()
    {
        GuestSubtitles.Test();
        SubdlSearch.Test();
        if(QuarterTurnPolicy.Normalize(-1)!=3||QuarterTurnPolicy.Normalize(4)!=0)throw new Exception("Video rotation policy");
        LabReleasePolicy.Test();
        var map=new Dictionary<string,string>();var a=ShortcutPolicy.Actions[0];
        if(!ShortcutPolicy.Assign(map,a,Key.P,ModifierKeys.Control)||ShortcutPolicy.Assign(map,ShortcutPolicy.Actions[1],Key.P,ModifierKeys.Control))throw new Exception("Shortcut conflict");
        Key key=Key.P;ModifierKeys mods=ModifierKeys.Control;
        if(!ShortcutPolicy.Translate(map,ref key,ref mods)||key!=Key.Space||mods!=ModifierKeys.None)throw new Exception("Shortcut routing");
        key=Key.Space;if(ShortcutPolicy.Translate(map,ref key,ref mods))throw new Exception("Old shortcut retained");
        var rows=new List<Entry>{new("a","A","Music"),new("b","B","Music"),new("c","C","Music")};
        if(!OrderPolicy.Move(rows,"a","c",true)||string.Join("",rows.Select(x=>x.Location))!="bca")throw new Exception("Reorder");
        var photos=new List<string>{"p1","l1","p2","l2"};
        if(OrderPolicy.Pair(photos,0,x=>x.StartsWith("p"))!=2||string.Join(",",photos)!="p1,p2,l1,l2")throw new Exception("Portrait pairing");
    }
}
