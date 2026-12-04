# Native list scrolling — experimental optimization

- Trackpad/wheel events are observed but never consumed, scaled, synthesized or delayed. macOS retains native scrolling physics.
- Library grid, list, playlist and keyboard scroll-to use no SwiftUI animation. Manual scrolling does not trigger automatic centering on track change. Artwork and lyric playback effects outside list areas remain governed by the existing master switch.
- Cached thumbnails display immediately; new local work waits until 180 ms without wheel input. Two concurrent local loads; ImageIO downsamples disk/embedded images on utility tasks to 320 px. Cache bounded by 600 entries and 64 MiB estimated decoded size. Negative local lookup cached 5 min. Native Quick Look still used for non-music files.
- Library metadata worker waits before new work and before applying online results. Existing in-flight requests can finish; currently playing item may still update. Rescan result waits until scrolling is idle. No playback engine, seek, audio or media source changes.
- Based on user's 19.2 s video showing rapid grid and playlist scrolling with thumbnails arriving progressively. No measured FPS improvement yet; native compilation and interaction QA pending.
