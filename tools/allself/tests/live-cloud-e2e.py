#!/usr/bin/env python3
"""Real public HTTPS signaling + decoded WebRTC frames, using synthetic media only."""
import asyncio, importlib.util, json, os, pathlib, re, sys, time, contextlib
from aiohttp import ClientSession, ClientTimeout
from aiortc import RTCPeerConnection, RTCConfiguration, RTCSessionDescription, RTCRtpReceiver
from aiortc.mediastreams import MediaStreamError

source=pathlib.Path(sys.argv[1]).resolve()
root=pathlib.Path(sys.argv[2]).resolve()
provider=sys.argv[3]
spec=importlib.util.spec_from_file_location('telegram_bot',source)
bot=importlib.util.module_from_spec(spec)
spec.loader.exec_module(bot)
root.mkdir(mode=0o700,parents=True,exist_ok=True)
folder=root/'session';folder.mkdir(mode=0o700)
os.environ['ALLSELF_STREAM_PROVIDER']='localhost.run' if provider=='localhost.run' else 'auto'
# Exercise only the requested provider, never silently count fallback as success.
real_plan=bot.tunnel_plan492
bot.tunnel_plan492=lambda cooldown,ngrok,preferred='auto':[(p,t) for p,t in real_plan(cooldown,ngrok,preferred) if p==provider]
# Use the same production sender, authentication, HTTPS health check, H264
# packetizer and peer negotiation. Hosted CI has no permission to capture a
# user's desktop, so replace only the input with a generated color pattern.
ff=bot.binary486('ffmpeg')
wrapper=folder/'synthetic-ffmpeg'
wrapper.write_text('#!'+sys.executable+'\nimport sys,os\nff='+repr(ff)+'\nif "-list_devices" in sys.argv:\n print("[0] Capture screen 0",file=sys.stderr);sys.exit(1)\nargs=sys.argv[1:];i=args.index("-i");args=["-hide_banner","-nostdin","-loglevel","error","-re","-f","lavfi","-i","testsrc2=size=640x360:rate=15"]+args[i+2:];os.execv(ff,[ff]+args)\n')
wrapper.chmod(0o700)
real_binary=bot.binary486
bot.binary486=lambda name:str(wrapper) if name=='ffmpeg' else real_binary(name)
# Keep hardware encoder and screen size filters from the actual app.
async def run():
    task=asyncio.create_task(bot.stream_run486(folder,480,15))
    pc=RTCPeerConnection(RTCConfiguration(iceServers=[]))
    frames=[]
    receiver=None
    try:
        deadline=time.monotonic()+130
        state={}
        while time.monotonic()<deadline:
            if task.done():
                await task
                raise RuntimeError('Tunnel exited before ready')
            state=bot.read(folder/'stream-state.json',{})
            if state.get('phase')=='ready':break
            await asyncio.sleep(.5)
        else:raise RuntimeError('Timed out waiting for HTTPS tunnel')
        assert state.get('provider')==provider
        url=state['url'];base,token=url.split('/watch/',1)
        print('PUBLIC_HTTPS_READY',provider,flush=True)
        async with ClientSession(timeout=ClientTimeout(total=60)) as http:
            async with http.get(base+'/watch/'+'0'*64) as response:
                assert response.status==403,('bad token',response.status)
            async with http.get(url) as response:
                assert response.status==200 and 'All Self' in await response.text()
            async with http.post(base+'/offer',json={},headers={'Authorization':'Bearer invalid'}) as response:
                assert response.status==403,('bad offer',response.status)
            print('AUTH_PAGE_AND_OFFER_PASS',provider,flush=True)
            transceiver=pc.addTransceiver('video',direction='recvonly')
            transceiver.setCodecPreferences([c for c in RTCRtpReceiver.getCapabilities('video').codecs if c.mimeType.lower()=='video/h264'])
            @pc.on('track')
            def on_track(track):
                nonlocal receiver
                receiver=track
            await pc.setLocalDescription(await pc.createOffer())
            async with http.post(base+'/offer',json={'sdp':pc.localDescription.sdp,'type':'offer'},headers={'Authorization':'Bearer '+token,'ngrok-skip-browser-warning':'1'}) as response:
                if response.status!=200:
                    raise RuntimeError('Offer failed HTTP '+str(response.status))
                answer=await response.json()
            await pc.setRemoteDescription(RTCSessionDescription(sdp=answer['sdp'],type=answer['type']))
            print('PUBLIC_SDP_EXCHANGE_PASS',provider,flush=True)
            for _ in range(5):
                while receiver is None:await asyncio.sleep(.1)
                frame=await asyncio.wait_for(receiver.recv(),20)
                plane=bytes(frame.planes[0])
                assert frame.width>0 and frame.height==480 and max(plane)-min(plane)>20
                frames.append((frame.pts,frame.width,frame.height))
            assert len({f[0] for f in frames})>=2
            print('DECODED_VIDEO_PASS',provider,'frames='+str(len(frames)),'size='+str(frames[-1][1])+'x'+str(frames[-1][2]),flush=True)
    finally:
        await pc.close()
        if not task.done():
            task.cancel()
            with contextlib.suppress(asyncio.CancelledError):await task
        else:
            with contextlib.suppress(Exception):task.result()
try:
    asyncio.run(asyncio.wait_for(run(),200))
except Exception as e:
    # Do not print a private viewing token or arbitrary raw provider logs.
    print('LIVE_E2E_FAIL',provider,type(e).__name__,str(e)[:300] if isinstance(e,RuntimeError) else '',flush=True)
    raise SystemExit(1)
