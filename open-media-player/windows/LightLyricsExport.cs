using System.IO;
using System.Text;
using System.Numerics;
using System.Globalization;
using NAudio.Wave;

namespace OpenMediaPlayer;

// Local signal measurements only: no model, transcription or network upload.
static class LightLyricsExport {
 record Frame(double Time,double Db,double Flux,double[] Chroma);
 static string F(double n)=>n.ToString("0.00",CultureInfo.InvariantCulture);
 public static string Package(string path,string title,string artist,string lyrics,bool vi,CancellationToken cancel){
  using var reader=new AudioFileReader(path);
  var duration=reader.TotalTime.TotalSeconds;
  int rate=reader.WaveFormat.SampleRate,channels=reader.WaveFormat.Channels;
  if(!double.IsFinite(duration)||duration<=0||duration>900||rate<8000||rate>384000||channels<1)
   throw new InvalidOperationException(vi?"Chế độ thử nghiệm hỗ trợ bài nhạc tối đa 15 phút.":"Experimental export supports local tracks up to 15 minutes.");
  const int n=2048;int dec=Math.Max(1,rate/22050);double step=n*dec/(double)rate;
  var buffer=new float[n*dec*channels];var fft=new Complex[n];var prev=new double[n/2];
  var win=Enumerable.Range(0,n).Select(i=>.5-.5*Math.Cos(2*Math.PI*i/(n-1))).ToArray();
  var frames=new List<Frame>();long sampleCount=0;
  while(true){
   cancel.ThrowIfCancellationRequested();
   int read=0,kRead;while(read<buffer.Length&&(kRead=reader.Read(buffer,read,buffer.Length-read))>0)read+=kRead;
   if(read==0)break;
   double square=0;
   for(int i=0;i<n;i++){double sum=0;int count=0;for(int j=0;j<dec;j++)for(int c=0;c<channels;c++){int idx=(i*dec+j)*channels+c;if(idx<read){sum+=buffer[idx];count++;}}double x=count>0?sum/count:0;square+=x*x;fft[i]=new Complex(x*win[i],0);}
   SpectrumReader.Transform(fft);
   double flux=0;var chroma=new double[12];
   for(int k=1;k<n/2;k++){double hz=k*rate/(double)(dec*n),mag=fft[k].Magnitude/n,value=Math.Log(1+mag*300);if(frames.Count>0)flux+=Math.Max(0,value-prev[k]);prev[k]=value;if(hz>=65&&hz<=3500)chroma[(int)Math.Round(69+12*Math.Log2(hz/440))%12]+=mag;}
   Normalize(chroma);frames.Add(new Frame(sampleCount/(double)rate,20*Math.Log10(Math.Max(1e-8,Math.Sqrt(square/n))),flux/(n/2),chroma));sampleCount+=read/channels;
  }
  if(frames.Count==0)throw new InvalidOperationException("No decodable PCM frames");
  var fluxes=frames.Select(f=>f.Flux).ToArray();double avg=fluxes.Average();
  var centered=fluxes.Select(x=>x-avg).ToArray();double norm=centered.Sum(x=>x*x);
  var tempos=new List<(double bpm,double score)>();
  if(norm>1e-12)for(int lag=1;lag*step<=1&&lag<centered.Length;lag++){if(lag*step<.3)continue;double dot=0;for(int i=lag;i<centered.Length;i++)dot+=centered[i]*centered[i-lag];tempos.Add((60/(lag*step),dot/norm));}
  double peak=frames.Max(x=>x.Db),threshold=fluxes.OrderBy(x=>x).ElementAt((int)((fluxes.Length-1)*.70)),last=-1;
  var onsets=new List<string>();for(int i=1;i<frames.Count-1;i++)if(fluxes[i]>threshold&&fluxes[i]>fluxes[i-1]&&fluxes[i]>=fluxes[i+1]&&frames[i].Time-last>=.25){last=frames[i].Time;onsets.Add(F(last));}
  int seconds=(int)Math.Ceiling(duration);var grid=Enumerable.Range(0,seconds).Select(_=>new double[12]).ToArray();var energy=new double[seconds];var changes=new double[seconds];var counts=new int[seconds];
  foreach(var frame in frames){int i=Math.Min(seconds-1,(int)frame.Time);counts[i]++;energy[i]+=frame.Db-peak;changes[i]=Math.Max(changes[i],frame.Flux);for(int k=0;k<12;k++)grid[i][k]+=frame.Chroma[k];}
  var rows=new List<string>();
  for(int i=0;i<seconds;i++){Normalize(grid[i]);int pitch=Array.IndexOf(grid[i],grid[i].Max());rows.Add(i+","+F(energy[i]/Math.Max(1,counts[i]))+","+F(changes[i]*1000)+","+pitch);}
  var means=Enumerable.Range(0,12).Select(k=>grid.Average(row=>row[k])).ToArray();
  foreach(var row in grid){for(int k=0;k<12;k++)row[k]-=means[k];Normalize(row);}
  var candidates=new List<(int lag,int start,double score)>();
  for(int lag=12;lag<=seconds-12;lag++){cancel.ThrowIfCancellationRequested();double rolling=0,best=-2;int index=0;var ring=new double[12];for(int i=0;i<seconds-lag;i++){double dot=0;for(int k=0;k<12;k++)dot+=grid[i][k]*grid[i+lag][k];rolling+=dot-ring[i%12];ring[i%12]=dot;if(i>=11&&rolling/12>best){best=rolling/12;index=i-11;}}if(best>.2)candidates.Add((lag,index,best));}
  var offsets=new List<int>();var repeats=new List<string>();
  foreach(var c in candidates.OrderByDescending(x=>x.score)){if(offsets.Any(x=>Math.Abs(x-c.lag)<3))continue;offsets.Add(c.lag);repeats.Add(c.start+","+(c.start+c.lag)+","+c.lag+","+F(c.score));if(repeats.Count==5)break;}
  var prompt=vi?"Tạo LRC UTF-8 trong một lượt từ lời người dùng và dữ liệu tín hiệu bên dưới. Ưu tiên LRC đúng bản thu nếu tìm được trên mạng. Giữ nguyên lời và đoạn lặp, không tự bịa. FFT không nhận dạng giọng hát; spectral onset không phải mốc bắt đầu câu. Nếu chỉ đủ căn cứ theo đoạn, ghi rõ mức C; không tuyên bố đã nghe MP3. Nếu thiếu lời, tìm nguồn hợp pháp và gửi URL trực tiếp để người dùng sao chép khi không thể xuất lời. Trả về khối LRC để sao chép và tệp nếu có thể. BẮT BUỘC CREDIT: cuối khối Copy và cuối tệp tải xuống phải có đúng một dòng credit hiển thị không chứa URL. Với LRC, gắn timestamp [mm:ss.xx] hợp lệ cho dòng Shared via Open Media Player by trisanghy ở khoảng 5 giây cuối bản thu, sau khi câu hát cuối kết thúc và trước khi nhạc kết thúc. Ví dụ nếu bài dài 04:49 và câu cuối đã hát xong: [04:44.00] Shared via Open Media Player by trisanghy. Không sao chép mốc ví dụ cho bài khác. Nếu phần nhạc kết quá ngắn, chọn mốc muộn nhất phù hợp, không che câu hát cuối; ghi rõ nếu mốc chỉ là ước lượng. Không dùng thẻ [by:] thay cho dòng hiển thị. Với TXT, thêm nguyên văn Shared via Open Media Player by trisanghy ở dòng cuối cùng. Giữ nguyên lời và timeline; không lặp credit, không đặt credit ngoài khối Copy. Credit không phải câu hát. Với LRC, sau credit thêm đúng một dòng chỉ có timestamp, không có chữ, tại thời lượng thực tế trừ 1 giây (ví dụ [04:48.00] cho bài 04:49). Không che câu hát cuối; nếu không đủ chỗ cho credit, ưu tiên lời hát." : "Create a UTF-8 LRC in one response using the supplied lyrics and signal measurements. Prefer verified exact-recording online LRC when available. Preserve lyrics and repeated lines. FFT does not recognize vocals; spectral onsets are not lyric timestamps. Label section-only estimates as approximate; never claim to have heard the MP3. If lyrics are missing, find legitimate sources and supply direct URLs if lyrics cannot be provided. Return a copyable LRC and a file if supported. REQUIRED CREDIT: append exactly one visible credit line without a URL inside the copyable block and downloadable file. For LRC, give Shared via Open Media Player by trisanghy a valid [mm:ss.xx] timestamp approximately five seconds before the recording ends, after the final sung phrase and before playback ends. For example, for a 04:49 track with vocals already finished: [04:44.00] Shared via Open Media Player by trisanghy. Do not reuse the example timestamp for other tracks. If the outro is shorter, use the latest suitable time without obscuring the final lyric; label timing uncertainty. Do not substitute a [by:] metadata tag for the visible line. For TXT, append Shared via Open Media Player by trisanghy verbatim as the final line. Preserve all lyrics and timestamps; do not duplicate the credit or place it outside the copyable block. Credit is not sung lyrics. For LRC, append one timestamp-only blank line at the actual duration minus one second (e.g. [04:48.00] for a 04:49 recording). Do not obscure the final sung line; if there is insufficient room for credit, prioritize the lyrics.";
  return "# Open Media Player — AI Free (experimental)\n"+prompt+"\n\nTitle: "+title+"\nArtist: "+artist+"\nDuration (s): "+F(duration)+"\n\n## User-provided lyrics\n"+lyrics+"\n\n## Tempo candidates (BPM:correlation)\n"+string.Join(",",tempos.OrderByDescending(x=>x.score).Take(3).Select(x=>F(x.bpm)+":"+F(x.score)))+"\n## Harmonic repeat candidates (start_s,repeat_s,offset_s,similarity; 12s window)\n"+string.Join("\n",repeats)+"\n## Spectral onset candidates (s)\n"+string.Join(",",onsets)+"\n## Per-second signal (s,relative_dB,flux_x1000,pitch_class_0_C)\n"+string.Join("\n",rows)+"\n";
 }
 static void Normalize(double[] values){double norm=Math.Max(1e-12,Math.Sqrt(values.Sum(v=>v*v)));for(int i=0;i<values.Length;i++)values[i]/=norm;}
}
