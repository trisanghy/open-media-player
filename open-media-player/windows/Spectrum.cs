using System.IO;
using System.Numerics;
using System.Windows;
using System.Windows.Media;
using NAudio.Wave;

namespace OpenMediaPlayer;

// Read a separate PCM stream without replacing VLC audio output. // Verified Windows vector UI and smoothness build (Run #715, 45cebf8).
sealed class SpectrumReader : IDisposable {
 static readonly float[] zeroBands=new float[64];
 CancellationTokenSource? job;
 double position;
 int active;
 readonly float[] bufferA=new float[64],bufferB=new float[64];
 int bufferIndex;
 float[] bands=zeroBands;
 public float[] Bands=>Volatile.Read(ref bands);
 public void Update(double seconds,bool playing){Volatile.Write(ref position,Math.Max(0,seconds));Volatile.Write(ref active,playing?1:0);}
 public void Open(string? path){
  try{job?.Cancel();}catch(ObjectDisposedException){}job=null;Volatile.Write(ref bands,zeroBands);Update(0,false);
  if(string.IsNullOrEmpty(path)||!File.Exists(path))return;
  var source=new CancellationTokenSource();job=source;
  _=Task.Run(async()=>{
   try{
    using var reader=new AudioFileReader(path);
    int channels=reader.WaveFormat.Channels,rate=reader.WaveFormat.SampleRate,n=2048;
    var samples=new float[n*channels];
    var fft=new Complex[n];
    var win=Enumerable.Range(0,n).Select(i=>.5-.5*Math.Cos(2*Math.PI*i/(n-1))).ToArray();
    var loBins=new int[64];
    var hiBins=new int[64];
    for(int i=0;i<64;i++){
     int lo=Math.Clamp((int)(35*Math.Pow(16000.0/35,i/64.0)*n/rate),1,n/2-1);
     int hi=Math.Clamp((int)Math.Ceiling(35*Math.Pow(16000.0/35,(i+1)/64.0)*n/rate),lo+1,n/2);
     loBins[i]=lo;
     hiBins[i]=hi;
    }
    bool hasRead=false;
    while(!source.IsCancellationRequested){
     if(Volatile.Read(ref active)==0){if(!source.IsCancellationRequested)Volatile.Write(ref bands,zeroBands);hasRead=false;await Task.Delay(80,source.Token);continue;}
     var t=Math.Min(reader.TotalTime.TotalSeconds,Volatile.Read(ref position));
     if(!hasRead||Math.Abs(reader.CurrentTime.TotalSeconds-t)>0.15){reader.CurrentTime=TimeSpan.FromSeconds(t);}
     hasRead=true;
     int read=reader.Read(samples,0,samples.Length);
     for(int i=0;i<n;i++){double value=0;for(int c=0;c<channels;c++){int j=i*channels+c;if(j<read)value+=samples[j];}fft[i]=new Complex(value/channels*win[i],0);}
     Transform(fft);
     var result=(bufferIndex^=1)==0?bufferA:bufferB;
     for(int i=0;i<64;i++){int lo=loBins[i],hi=hiBins[i];double peak=0;for(int k=lo;k<hi;k++)peak=Math.Max(peak,fft[k].Magnitude/n);result[i]=(float)Math.Clamp(Math.Pow(peak*8,.55),0,1);}
     if(!source.IsCancellationRequested)Volatile.Write(ref bands,result);
     await Task.Delay(24,source.Token);
    }
   }catch(OperationCanceledException){}catch{if(!source.IsCancellationRequested)Volatile.Write(ref bands,zeroBands);}
   finally{source.Dispose();}
  });
 }
 internal static void Transform(Complex[] a){
  int n=a.Length;
  for(int i=1,j=0;i<n;i++){int bit=n>>1;for(; (j&bit)!=0;bit>>=1)j^=bit;j^=bit;if(i<j)(a[i],a[j])=(a[j],a[i]);}
  for(int length=2;length<=n;length<<=1){var w=Complex.FromPolarCoordinates(1,-2*Math.PI/length);for(int i=0;i<n;i+=length){var z=Complex.One;for(int j=0;j<length/2;j++){var u=a[i+j];var v=a[i+j+length/2]*z;a[i+j]=u+v;a[i+j+length/2]=u-v;z*=w;}}}
 }
 public void Dispose(){try{job?.Cancel();}catch(ObjectDisposedException){}job=null;}
}

sealed class SpectrumView:FrameworkElement {
 public static readonly string[] Names={"Classic bars","Rounded bars","Mirror bars","Dot matrix","Segmented bars","Smooth wave","Twin waves","Frequency line","Filled wave","Radial spokes","Radial dots","Pulse ring","Orbit rings","Starburst","Skyline","Peak dots","Diagonal bars","Semicircle","Layered wave","Ribbon","Liquid glow","Crystal peaks","Ribbon mesh","Starlight dots","Soft mist","Mint flow","Studio glow bars"};
 public int StyleIndex{get;set;}=1;
 public bool Preview{get;set;}
 public bool Rim{get;set;}
 public Brush Ink{get;set;}=Brushes.White;
 readonly double[] smooth=new double[64];
 TimeSpan last;
 double phase;
 Pen? barPen,inkThinPen,radialPen,radialOrbitPen,wavePen;
 Brush? barPenBrush,inkThinPenBrush,radialPenBrush,radialOrbitPenBrush,wavePenBrush;
 double barPenThickness,inkThinPenThickness,radialPenThickness,radialOrbitPenThickness,wavePenThickness;
 public static bool Radial(int style)=>style is >=9 and <=13 or 17;
 public SpectrumView(){IsHitTestVisible=false;}
 public void Frame(float[] values,TimeSpan time,bool animate){
  if(!IsVisible)return;
  double dt=last==default?1.0/60:Math.Clamp((time-last).TotalSeconds,0,.1);last=time;
  for(int i=0;i<smooth.Length;i++){double target=values[i];double factor=1-Math.Exp(-dt*(target>smooth[i]?24:10));smooth[i]=animate?smooth[i]+(target-smooth[i])*factor:target;}
  phase+=dt;InvalidateVisual();
 }
 static Brush Gradient(double opacity=1,bool mint=false){
  var brush=new LinearGradientBrush{StartPoint=new Point(0,.5),EndPoint=new Point(1,.5),Opacity=opacity};
  var colors=mint?new[]{Colors.White,Color.FromRgb(112,197,173),Colors.White}:new[]{Color.FromRgb(116,77,221),Color.FromRgb(46,180,244),Color.FromRgb(77,216,171),Color.FromRgb(250,195,77),Color.FromRgb(230,64,149)};
  for(int i=0;i<colors.Length;i++)brush.GradientStops.Add(new GradientStop(colors[i],i/(double)(colors.Length-1)));brush.Freeze();return brush;
 }
 static readonly Brush rainbow=Gradient(),rainbowFill=Gradient(.24),mintBrush=Gradient(.82,true),mintFill=Gradient(.12,true),defaultWaveFill=CreateFrozenBrush(Color.FromArgb(30,255,255,255));
 static Brush CreateFrozenBrush(Color color){var b=new SolidColorBrush(color);b.Freeze();return b;}
 static Pen CreateFrozenPen(Brush brush,double thickness,bool roundCaps=false){
  var frozenBrush=brush.IsFrozen?brush:brush.Clone();
  if(!frozenBrush.IsFrozen)frozenBrush.Freeze();
  var pen=new Pen(frozenBrush,thickness);
  if(roundCaps){pen.StartLineCap=PenLineCap.Round;pen.EndLineCap=PenLineCap.Round;}
  pen.Freeze();
  return pen;
 }
 static Pen GetCachedPen(ref Pen? cached,ref Brush? cachedBrush,ref double cachedThickness,Brush brush,double thickness,bool roundCaps=false){
  if(cached==null||!ReferenceEquals(cachedBrush,brush)||Math.Abs(cachedThickness-thickness)>1e-4){
   cached=CreateFrozenPen(brush,thickness,roundCaps);
   cachedBrush=brush;
   cachedThickness=thickness;
  }
  return cached;
 }
 // Shared immutable alpha mask for wave outlines, fills and preview tiles.
 static readonly Brush waveEdgeMask=CreateWaveEdgeMask();
 static Brush CreateWaveEdgeMask(){
  var mask=new LinearGradientBrush{StartPoint=new Point(0,.5),EndPoint=new Point(1,.5)};
  foreach(var stop in new (double offset,byte alpha)[]{(0,0),(.02,41),(.045,153),(.085,255),(.915,255),(.955,153),(.98,41),(1,0)})
   mask.GradientStops.Add(new GradientStop(Color.FromArgb(stop.alpha,255,255,255),stop.offset));
  mask.Freeze();return mask;
 }
 double Level(int i)=>Preview?(.16+.75*Math.Abs(Math.Sin(i*.23)*Math.Cos(i*.37)))*(.4+.6*Math.Sin(Math.PI*i/64)):smooth[Math.Clamp(i,0,63)];
 protected override void OnRender(DrawingContext dc){
  base.OnRender(dc);double w=ActualWidth,h=ActualHeight;if(w<2||h<2)return;
  int style=Math.Clamp(StyleIndex,0,26);var brush=style>=20?(style==25?mintBrush:rainbow):Ink;
  if(Radial(style)){DrawRadial(dc,w,h,style,brush);return;}
  if(style is 5 or 6 or 7 or 8 or 18 or 19 or >=20 and <=25){dc.PushOpacityMask(waveEdgeMask);try{DrawWave(dc,w,h,style,brush);}finally{dc.Pop();}return;}
  double dx=w/64,bar=Math.Max(1,dx*.55),baseline=h*.84;
  var pen=GetCachedPen(ref barPen,ref barPenBrush,ref barPenThickness,brush,Math.Max(1,bar*.8),true);
  var thinInkPen=style==14?GetCachedPen(ref inkThinPen,ref inkThinPenBrush,ref inkThinPenThickness,Ink,1):null;
  for(int i=0;i<64;i++){
   double amp=Level(i),height=Math.Max(1,amp*h*.72),x=(i+.5)*dx;
   if(style==3||style==4){int count=(int)Math.Ceiling(height/Math.Max(3,h/13));for(int j=0;j<count;j++){double y=baseline-j*Math.Max(3,h/13);if(style==3)dc.DrawEllipse(brush,null,new Point(x,y),bar*.32,bar*.32);else dc.DrawRectangle(brush,null,new Rect(x-bar/2,y-2,bar,Math.Max(1,h/16)));}}
   else if(style==16)dc.DrawLine(pen,new Point(x-dx*.2,baseline),new Point(x+dx*.3,baseline-height));
   else {double radius=style is 1 or 2 or 26?bar/2:0;double bottom=style==2?h*.5:baseline;double y=bottom-height*(style==2?.5:1);dc.DrawRoundedRectangle(brush,null,new Rect(x-bar/2,y,bar,bottom-y),radius,radius);if(style==2)dc.DrawRoundedRectangle(brush,null,new Rect(x-bar/2,bottom,bar,height*.5),radius,radius);if(style==15)dc.DrawEllipse(Ink,null,new Point(x,y-3),bar*.32,bar*.32);if(style==14)dc.DrawLine(thinInkPen!,new Point(x-dx/2,y),new Point(x+dx/2,y));}
  }
 }
 void DrawRadial(DrawingContext dc,double w,double h,int style,Brush brush){
  double radius=Math.Min(w,h)*(Rim?.41:.27),max=Math.Min(w,h)*.18;var center=new Point(w/2,h/2);
  var pen=GetCachedPen(ref radialPen,ref radialPenBrush,ref radialPenThickness,brush,1.4,true);
  if(style==12){var orbitPen=GetCachedPen(ref radialOrbitPen,ref radialOrbitPenBrush,ref radialOrbitPenThickness,brush,.7);for(int i=0;i<3;i++)dc.DrawEllipse(null,orbitPen,center,radius+i*max*.22,radius+i*max*.22);}
  var ring=new StreamGeometry();using(var ctx=ring.Open()){for(int i=0;i<=64;i++){double a=(style==17?Math.PI:0)+(style==17?Math.PI:2*Math.PI)*i/64;double r=radius+Level(i%64)*max;var p=new Point(center.X+Math.Cos(a)*r,center.Y+Math.Sin(a)*r);if(i==0)ctx.BeginFigure(p,false,false);else ctx.LineTo(p,true,false);if(i==64)continue;var b=new Point(center.X+Math.Cos(a)*radius,center.Y+Math.Sin(a)*radius);if(style==10)dc.DrawEllipse(brush,null,p,1.5,1.5);else if(style!=11&&style!=12)dc.DrawLine(pen,b,p);}}
  if(style==11||style==12)dc.DrawGeometry(null,pen,ring);
 }
 void DrawWave(DrawingContext dc,double w,double h,int style,Brush brush){
  int layers=style switch{6=>2,18=>4,19=>6,20=>4,22=>12,23=>4,24=>5,25=>8,_=>1};
  var strokePen=GetCachedPen(ref wavePen,ref wavePenBrush,ref wavePenThickness,brush,style==21?1.5:1.1);
  for(int layer=0;layer<layers;layer++){
   bool fill=style is 8 or 20 or 21 or 24 or 25;double baseline=fill?h*.88:h*.52;
   var path=new StreamGeometry();var points=new Point[65];
   for(int i=0;i<=64;i++){double x=i/64.0,amp=Level(i%64);if(i==64)amp=Level(63);double wave=Math.Sin(x*10+phase*.8+layer*.35);double y=fill?baseline-h*(amp*.60+Math.Abs(wave)*amp*.12)-layer*h*.025:baseline-h*amp*wave*.40+layer*h*.026;points[i]=new Point(w*x,y);}
   using(var c=path.Open()){c.BeginFigure(points[0],fill,fill);for(int i=1;i<points.Length;i++){var p=points[i];var prev=points[i-1];if(style==21)c.LineTo(p,true,false);else{double x=(prev.X+p.X)/2;c.BezierTo(new Point(x,prev.Y),new Point(x,p.Y),p,true,false);}}if(fill){c.LineTo(new Point(w,baseline),true,false);c.LineTo(new Point(0,baseline),true,false);}}
   if(style==23){foreach(var p in points)dc.DrawEllipse(brush,null,p,1.2,1.2);continue;}
   Brush? area=fill?(style==25?mintFill:style>=20?rainbowFill:defaultWaveFill):null;
   dc.PushOpacity(1.0/(1+layer*.22));dc.DrawGeometry(area,strokePen,path);dc.Pop();
  }
 }
}
