# Global effects switch (preview)

Settings → Enable all effects (default on). Stored in UserDefaults media.effectsEnabled.
Off: all custom SwiftUI animations (artwork, thumbnails, button presses, navigation, lyrics, lists, fullscreen controls), menu-bar pulse, track audio fade and video seek fade are bypassed. Existing pending track/seek is completed when toggled off; gain is restored. Lyrics still follow the active line immediately and player functionality is unchanged. macOS Reduce Motion remains honored independently for visual effects. System-owned sheet/window animations and native scroll physics are outside the app effect switch.

English/Vietnamese translations checked for key parity. Native compile and interaction tests pending.
