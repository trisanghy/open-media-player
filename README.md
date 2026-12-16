# ASO2 Telegram Launcher 1.3.0

Data-only menu manifest. ASO2 1.0.53 or newer supports dynamic configuration. Owner /launcher refreshes this manifest independently of app version.

- Up to 100 visible slash commands in manifest order; names and descriptions can be added, removed or reordered.
- Up to 256 aliases mapping new names to installed command capabilities, e.g. `"aliases":{"macinfo":"system"}`. Aliases cannot replace built-in commands, target internal callback tokens or chain.
- Up to 32 menu groups including main, 98 configured buttons per group, 8 per row. Optional `titles` provides group titles.
- Native handlers and local permission checks still apply. No executable content, arbitrary shell commands, arbitrary paths or downloadable scripts. New native capabilities need an app update.
- Increment manifest version for every change. Keep ABI 2. Use a supported command or alias as the action, or an existing group name for navigation.
- Telegram callback data must fit 64 bytes. Manifest limit 256 KiB.
