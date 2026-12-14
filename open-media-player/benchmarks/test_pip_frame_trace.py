"""Run with python3 benchmarks/test_pip_frame_trace.py (no macOS required)."""
import math
from pathlib import Path
runner=Path(__file__).with_name('OMP_SelfOptimize_Auto.command').read_text()
source=runner[runner.index('def pip_frame_trace_errors('):runner.index('\ndef pip_real_frame_suite():')]
exec(compile(source,'pip_frame_trace_errors','exec'))
def p(t,w,h,x,y=20):return dict(t_ms=t,width=w,height=h,x=x,y=y)
screen=dict(screen_min_x=0,screen_min_y=0,screen_max_x=1000,screen_max_y=800)
good=[p(0,180,320,620),p(120,250,250,550),p(240,320,180,480)]
assert pip_frame_trace_errors(good,16/9,screen)==[]
assert pip_frame_trace_errors([good[0],p(60,100,350,700),good[-1]],16/9,screen)==['animation_geometry_reversal']
assert 'animation_anchor_drift' in pip_frame_trace_errors([good[0],p(240,320,180,450)],16/9,screen)
assert 'animation_final_ratio_mismatch' in pip_frame_trace_errors([good[0],p(240,320,200,480)],16/9,screen)
assert pip_frame_trace_errors(good[:1],16/9,screen)==['animation_trace_incomplete']
assert pip_frame_trace_errors([good[0],p(240,0,180,480)],16/9,screen)==['animation_trace_invalid']
assert 'animation_time_reversed' in pip_frame_trace_errors([good[0],p(-1,250,250,550),good[-1]],16/9,screen)
clamped=[p(0,180,320,0),p(120,250,250,0),p(240,320,180,0)]
assert pip_frame_trace_errors(clamped,16/9,screen)==[]
print('8/8 trace regression checks passed')
