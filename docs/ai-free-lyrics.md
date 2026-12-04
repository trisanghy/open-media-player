# AI Free lyrics export / Xuất TXT AI Free

Experimental feature in Import lyrics on macOS and Windows. Choose or paste lyrics, or use the current track's lyrics/local sidecar; click Export AI Free TXT, select a file location, then upload only that TXT to your AI. Import the returned LRC through the existing lyrics editor. No automatic upload, no new runtime dependency or model. Local tracks with decodable PCM up to 15 minutes only. Signal summaries approximate timing; they do not identify sung words. AI access, upload limits, timing quality and output format depend on the external service.

## Preview acceptance checklist (not yet executed)
- Build macOS/Windows previews; capture screenshots of Import lyrics and export status.
- Export a local MP3 with and without lyrics; verify UTF-8, title, duration, ordered onset candidates and per-second data.
- Compare repeat offsets on a synthetic repeating track; verify silent input has no false confidence and unsupported files show an error.
- Check playback stays responsive and existing full audio/prompt copy still works.
- Test a single TXT in an actual Free account; compare LRC against listening and verify import. Do not publish private audio/lyrics in public CI artifacts.
