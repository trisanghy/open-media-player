# Media metadata fallback (preview)

- Artwork: embedded/sidecar, iTunes VN/US, Deezer track, MusicBrainz + Cover Art Archive. If no match, Deezer exact artist portrait, then Wikipedia vi/en exact musician title; portrait is in-memory only so it cannot permanently block exact artwork.
- Lyrics: local LRC, LRCLIB exact/fuzzy duration matching, lyrics.ovh plain-text fallback. No generated timestamps.
- SRT: OpenSubtitles and optional SubDL key (https://subdl.com/api-doc). SubDL raw unpacked SRT only; no ZIP extraction yet. Exact title/year, episode and language checks where available. Results show provider and require user selection; invalid SRT rejected before attach. Credentials remain session-only. Online lookup remains opt-in.
- Provider availability, quota and accuracy vary. No guarantee of all titles or artwork. Native compile and network testing pending.
