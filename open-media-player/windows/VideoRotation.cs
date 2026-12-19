using System;
using System.Windows;

namespace OpenMediaPlayer;
internal static class QuarterTurnPolicy { public static int Normalize(int turns)=>((turns%4)+4)%4; }
sealed partial class MainWindow
{
    int videoQuarterTurns;
    string? videoRotationLocation,rotationSubtitle;
    void RotateLocalVideo(int turns,bool reset=false)
    {
        if(current is not Entry item||item.Kind!="Videos"||!item.Uri.IsFile||castName.Length>0||pipWindow!=null||!player.IsSeekable||player.Length<=0)return;
        int next=reset?0:QuarterTurnPolicy.Normalize(videoQuarterTurns+turns);
        if(next==videoQuarterTurns)return;
        double position=Math.Max(0,player.Time/1000.0);bool pause=!player.IsPlaying;string? subtitle=originalSubtitle;
        videoRotationLocation=item.Location;videoQuarterTurns=next;
        // LibVLC 3 video filters are selected before creating the decoder. Reopen
        // the same media, retaining the last playhead, pause state and subtitle.
        CancelTrackTransition();PlayNow(item,position,pause);rotationSubtitle=subtitle;
        status.Text=L("Video rotation: ","Góc xoay video: ")+(next*90)+"°";
    }
}
