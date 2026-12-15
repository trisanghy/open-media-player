# ASO2 1.0.1 — macOS độc lập

Tách Telegram transport và RTMPS ra khỏi ASO. Không chạy OMP, Chrome, Codex, AI hay bộ benchmark. Giao diện AppKit từ Open RTMP standalone (4edc9d4e26cf296acdadfedeef043e44dc841604), Telegram API/RTMP parser và RTMP worker/codec từ ASO Telegram module 1.0.36 (65c18e4ebb2ba6c000e9be529d7b32be7b331cd1). Không sao chép token hoặc cấu hình ASO.

- Bundle ID: com.trisanghy.aso2; dữ liệu: ~/Library/Application Support/ASO2; token và key lưu cục bộ 0600.
- Bot riêng, ghép đôi 6 số (5 phút), chat riêng chủ sở hữu; không dùng chung token với ASO/TA. Không tự phát khi mở app.
- RTMPS Telegram: 480/720/1080p, 15/30/60 FPS, CPU/GPU, test màu 60 giây, thời lượng 1–1440 phút, dừng, trạng thái, lỗi gần nhất, link kênh riêng.
- /rtmp, /rtmp 5, /rtmpfps60, /rtmptest, /rtmpoff, /rtmpstatus, /rtmpdiag, /rtmpview, /version.
- Bản đầu chỉ mang Telegram transport và lệnh RTMP; chưa chuyển các lệnh ChatGPT, WebRTC, live ảnh, Mini App hoặc tự cập nhật qua Telegram. Không phải full clone module.
- CI tạo ZIP/DMG riêng arm64 và x86_64, đóng gói FFmpeg, kiểm tra Telegram offline, FLV encode/decode 15/60 FPS, RTMP loopback, TLS. Cần xác minh CI và thử Screen Recording trên Mac thật trước khi coi là ổn định.

License: GPL-3.0-or-later, see LICENSE. Cấu hình mới bằng UI, không chia sẻ bí mật lên GitHub.

1.0.9: local and Telegram app update, separate launcher 1.1.2, global Live stop, no WebRTC or Control Center menu. ARM64 only.

1.0.10: supported-only ASO-style launcher, exhaustive callback routing tests, mocked capture/record/live/stop and interruptible RTMP probes.

1.0.11: installer reuses the exact valid installed Keychain signing identity (or a verified local ASO/OMP identity for ad-hoc migration), checks prior designated requirement before replacement, and exposes native screen recording permission status/request. No TCC modification; ad-hoc fallback explicitly warns; one-time reauthorization may be necessary.

1.0.12: /live and /rtmp run until stopped; numeric suffix means minutes (1–1440); livei1/2/5 and livep/rtmpp resolution commands avoid ambiguity. Photo messages carry inline controls and current selections. Existing consent and owner checks remain required.

1.0.13: simplified launcher 1.2.1; prioritize authorized app update, stop active media and RTMP, pause other bot commands, report update phase and distinguish current version from installation. ARM64 only.

1.0.14: fix obsolete slash-menu assertion; owner-only file browser, download/upload and folder creation in locally selected shared folder; no overwrite, hidden files or symlinks, 20 MB limit. Update waits for active file work.

1.0.15: automatic paired-owner document receipt into Downloads after local opt-in; batch transfers and multi-selection inline buttons; no caption required; retain separate shared-folder browse permission. Duplicate files get numbered suffixes.

1.0.17: browse installed macOS applications and remotely open locally approved apps through paired-owner Telegram buttons. No shell commands, arbitrary paths or wake/power-on. ARM64 only.

1.0.18: native IOKit display idle-sleep assertion, timed 1–1440 minutes or indefinite while ASO2 runs, local and paired-owner Telegram controls; release on expiry or exit. Does not modify lock-screen or system sleep settings.

1.0.19: Finder-style file favorites limited to six locally approved personal folders; Applications opens existing app browser; no Users or system browsing. Preserve Downloads inbox and batch selection within a folder.

1.0.20: compact native dark dashboard based on approved mockup, grouped Live/Telegram/permissions/tools cards, separate advanced settings panel, scroll-safe layout, independent RTMP and bot saves. Retain permissions and existing functionality.

1.0.21: receive Telegram photo arrays (largest resolution), video, animation, audio, voice and documents into Downloads; generate missing filenames, handle optional file size with bounded streaming, report batch outcomes and test actual file writing using mocked network. Existing paired-owner and local consent checks retained.

1.0.22: paired-owner startup and macOS system-wake notifications with local event time, app and active launcher versions, RTMP/media/awake/permission status. Separate retry queue until Telegram reconnects; no notification on window focus. No credentials transmitted.

1.0.23: approved purple sidebar dashboard with five real pages (Home/Live/File/Apps/Settings); one contextual Live start/stop button, native permission/receive controls, awake selector, actual active launcher version and connection status, RTMP/Python/FFmpeg architecture unchanged. No duplicate advanced panel.

1.0.24: owner-only /menu and /start handled directly by Telegram transport even during updates; read-only submenu navigation available during update; Swift polling timer uses common run-loop modes; regression tests for menu routing and authorization. No architecture migration or checkpoint changes.

1.0.25: 100 installed applications per logical Telegram page, split into 50-button messages, reusable short-lived owner-bound launch buttons. Existing enabled app/file sharing migrates to all installed standard apps and six basic folders; explicit off or missing consent remains off. One local enable-all control for each. Stable branch only.

1.0.26: local persistent menu-bar visibility toggle with Dock/Applications reopen; canonical 14 Telegram slash commands in requested order, expanded help and legacy aliases retained. Launcher 1.2.6 requires the updated app validator.

1.0.27: optional owner-only text AI chat with OpenAI Responses or Gemini generateContent; local API keys stored in permission-restricted ai-chat.json, independent configuration, bounded in-memory conversation history, /newchat, background queue, no tools or command execution. API usage billed independently. Default off. Stable branch only.

1.0.28: /c and /chat captions explicitly route photo/document albums to selected AI using in-memory bounded downloads, one request per album. Normal uploads retain existing Downloads batch queue. Common AI attachments: JPEG/PNG/WebP, PDF, UTF-8 text; OpenAI also DOCX/XLSX/PPTX. Max 10 files and 12 MiB total per AI batch, no local file writes; unknown formats rejected without Downloads fallback. Album settle window 5s.

1.0.29: /c and /chat share the automatic Vietnamese analysis prompt, preserving additional user instructions. Remove extension allowlist; infer content MIME with text/signature detection, declared MIME or generic binary fallback. Provider/model may still reject unsupported types; no Downloads fallback. Existing 12 MiB/10 file limits retained.

1.0.30: AI model dropdowns fetched directly with local user API keys, Gemini pagination and generateContent filtering, OpenAI text-model heuristic filter; refresh when Settings opens, every two minutes while visible and manually. Preserve existing selection on refresh, no hardcoded new-install model. Compact 880x550 window, close hides rather than quits, respect existing startup-hidden setting. Catalog parsing selftest; live API entitlement not guaranteed by listing.

1.0.31: accessory activation policy removes Dock icon even while the compact window is open; reopen through Applications. Close hides window, explicit local Quit in Settings. Retain status-bar indication during active screen capture/RTMP regardless of idle menu preference. No changes to pairing, permissions, or OS privacy indicators.

1.0.32: verified application restart; no obsolete artifact fallback. AI dropdowns only show current authenticated catalog entries for the corresponding key and omit unverified saved model IDs. Model listing does not guarantee generation quota. Existing permissions unchanged.

1.0.33 experimental account-based AI: official Sign in with ChatGPT dynamic local registration, PKCE, verified ID token, plan scopes, serialized refresh, streamed Responses without API key or paid-key fallback; single account per local installation, model catalog from plan token. Gemini disabled pending supported account integration. Existing attachment queue retained. Requires browser consent and eligible ChatGPT plan. CI tests contracts only; live OAuth not yet verified.

1.0.34 experimental Gemini conversational interface via installed unmodified Google Antigravity CLI; local account sign-in, dynamic model catalog, no API key fallback, strict deny rules for file/command/MCP/web tools, AI credits off. Text and UTF-8 attachments only (256 KiB). Requires official CLI installation and local login. No changes to remote-control permissions. Tests cover parser and settings contract; live CLI/account behavior not yet verified.

1.0.35: fix two Swift compiler errors in the Gemini setup alert comparisons found in macOS ARM64 CI 49522293020; no functional or permission changes.

1.0.36: separate documented standalone agy models catalog command from inference-only flags; accept bare model IDs and expose sanitized CLI failure categories. Keep login and usage checks and inference permissions unchanged. Add mocked command sequence regression test. Real account verification still required.

1.0.37: update audit: validate signed old/new designated requirements in both directions before replacement when a stable existing signing identity is available; installer launch receipt reports actual CGPreflightScreenCaptureAccess result, and Telegram update status distinguishes app launch from OS consent. Add direct local privacy-settings button and explicit Quit & Reopen guidance. No TCC changes or guarantees for ad-hoc or OS reauthorization. Existing local signing identity selection remains unchanged.

1.0.38: fail closed before replacing an installed ad-hoc ASO2 unless the user explicitly authorizes reauthorization in a local installer invocation. Telegram updater strips ASO2_LOCAL_REAUTH_APPROVAL and reports blocked signing migration, preserving the installed app. Stable signed updates keep existing two-way designated requirement checks. Local override is explicit, not a way to bypass macOS consent; no stable signer means future ad-hoc updates may still require consent. CI tests signing policy branches.

1.0.39: compact active menu-bar label to a single visible status dot for photo/video and RTMP; descriptive tooltip and accessibility label retained. Active indicator stays visible regardless of idle preference; macOS privacy indicators and permissions unchanged. Add title selftest.

1.0.40: paired-owner, session-scoped inline RTMP controls below the channel link (480/720/1080p, 15/30/60 FPS, stop). Quality changes stop then restart the existing stream, retaining the original duration limit, encoder and local OS capture authorization; stale buttons cannot start a new stream. Stop/update cancels pending quality changes. Offline route and keyboard selftests; real Telegram viewer not verified.

1.0.41: File browser displays 100 eligible items per page (two buttons per row), page/total counters and navigation; preserve 100-file selection and existing scoped access checks. Expand bounded action cache and add 205-file pagination regression test.

1.0.42: split each 100-item file page across up to two 50-item Telegram messages to respect inline keyboard limits. Both halves refresh together when selecting files; stale second half cleared on short pages. Add message-count, button-limit and paired-edit regression coverage.

1.0.43: optional local-consent single screenshot after launch/wake, selectable delay after Telegram readiness, bound to paired owner/token. Visible automatic capture status; skip locked/inactive sessions, active Live and updates. No automatic enabling or OS permission modification. Short-lived local readiness check before capture/upload and mocked scope test. Physical wake/lock behavior still needs device validation.

1.0.44: extend optional wake/start screenshot delay to 10, 20, 30 and 60 minutes, retain existing choices, and extend pending lifetime by selected delay plus the existing 10-minute connection allowance. Existing local opt-in, paired owner, visible status, unlocked desktop and cancellation checks unchanged. Add delay regression selftest.

1.0.45: preselect optional automatic screenshots in initial setup without activating capture before local confirmation. Add a dedicated disable button that cancels pending requests and persists OFF; disabling screen sharing or remote control also disables automatic screenshots. Preserve explicit OFF across updates. Existing authorization/visibility checks unchanged.

1.0.46: Telegram Launcher 1.2.7 adds automatic screenshot status and persistent OFF controls to Settings. Local confirmation and delay editing remain in the desktop app. Owner-only routing tests; prior Launcher 1.2.6 remains accepted by new transport.

Windows 1.0.34-win.1: merge Mac 1.0.30–1.0.34 while retaining win.3 audit fixes, drive picker, consent and batch queue. Windows browser-based ChatGPT plan sign-in with DPAPI encrypted credentials and cross-process file lock, official local Antigravity CLI path, account model dropdowns refreshed on open and every two minutes, no API-key fallback, compact layout. Mac-specific restart installer, Dock/menu bar and RTMP remain platform-specific/unported. CLI/account behavior requires real account validation. Existing key credentials are not reused by account mode.

Windows 1.0.42-win.1: merge eight Mac commits 1.0.35–1.0.42, adapt the standalone Gemini model catalog and sanitized failure messages, 100-item file/drive browsing pages in two messages, and pagination regression tests. Retain Windows-specific account credential protection and local consent. Mac signing, menu bar and RTMP changes are merged as source history only, not Windows runtime features. RTMP, video recording and Windows updater are still unported.

Windows 1.0.43-win.1: explicit local opt-in for a single screenshot after ASO2 launch/wake, configurable 5–300 second delay after bot readiness, visible cancelable countdown, active/unlocked desktop check, paired-owner/token binding, persisted consent for auto-reconnect when the app is launched. No automatic OS startup registration, no file/app permission restoration, no locked-screen capture; wake detection uses Windows elapsed versus unbiased interrupt clocks. Offline tests, real device validation pending.

Windows 1.0.45-win.1: sync Mac 1.0.44–1.0.45; extend automatic screenshot delays through 60 minutes, adjust lifetime and show human-readable delays. Preselect enabled on first setup but require local confirmation before activating, add explicit disable button, persist OFF and cancel pending requests. Preserve prior local consent and visible countdown. Add delay/default regression assertions.

Windows 1.0.46-win.1: merge Mac Telegram launcher changes and add paired-owner status and persistent disable controls to native Windows Telegram menu. Local authorization and delay editing remain on Windows. Add command regression coverage.

Windows 1.0.46-win.2: assert and consume the earlier pairing event in the regression test before checking automatic screenshot disable event. No change to capture authorization.

Windows 1.0.47-win.1: actual 11-button delay grid in local settings and Telegram; changing future delays remotely requires explicit local permission and an already authorized capture feature. No remote enabling. Delay edits cancel pending capture. Merge Mac 1.0.47 and test owner scope and permission.

Windows 1.0.48-win.1: merge Mac borderless UI; remove native caption on main window, preserve normal resize/system controls/taskbar and provide compact custom close/minimize/maximize and drag header. Fall back to native caption if styling fails. Native auxiliary dialogs unchanged. GUI smoke verifies window style; isolate permission test fixture and assert rejected delay produces no event plus rejection message. No change to automatic capture permissions.
