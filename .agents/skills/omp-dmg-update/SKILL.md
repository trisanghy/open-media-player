---
name: omp-dmg-update
description: Mandatory one-command macOS DMG update workflow for OMP Lab and Self Optimize; use whenever asked to install, update, or provide a DMG command.
---

# OMP macOS DMG updates — mandatory

User requirement (2026-12-17): never deliver a command that only downloads a DMG and opens Finder. No manual drag-and-drop.

- Resolve the newest successfully published DMG for the requested channel (Lab or Self Optimize) and Mac architecture. Never silently switch channel, rebuild, or guess a release URL. Verify asset availability; use authenticated GitHub access if necessary.
- Download with HTTP failure checking and retries; verify published checksum when available, verify disk image and app signature. Mount privately with `hdiutil attach -nobrowse -noautoopen` and a unique mount point. Do not call `open` on the DMG or mounted volume.
- Locate the actual installed application, checking /Applications and ~/Applications and the running app path; verify bundle identifier. Do not overwrite an unrelated app or silently choose between ambiguous duplicates. Quit the matching app and verify it has exited.
- Stage and validate the replacement bundle before replacing the old bundle; preserve user data, settings, signing identity and permissions where supported. Never delete preferences, keychain or TCC data, bypass Gatekeeper, or re-sign to force an update. Keep a rollback path on failed installation.
- Install in the existing location, using normal authorization if needed. Verify the installed bundle identifier, version/build and signature against the downloaded app.
- Detach the private mount and clean temporary files; reopen the installed application (not the DMG or mounted app), and report the installed version and actual result. Clean up on failure, with a clear error; never report success prematurely.
- Provide a single copy/paste terminal command or a single executable updater that does all of this. Prefer an existing verified updater if it meets the entire contract. An already available compatible release must not trigger a rebuild.
- Scope: both Lab and Self Optimize. This rule applies to shell scripts, .command launchers, and chat-generated installation commands. It grants no permission to modify other branches.
