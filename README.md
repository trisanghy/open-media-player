# ASO2 Launcher 1.0.0

Independent universal macOS launcher (13+). App bundle com.trisanghy.aso2.launcher. Separate source and download branches. Checks ASO2 and launcher versions independently. App update resolves the current ASO2 source commit and invokes its installer. Launcher update verifies its DMG checksum and bundle signature before replacing its own bundle. Keeps ASO2 data and credentials untouched. No background auto-updates; user presses a button. GitHub CI must pass before publication. Based on ASO's exact-ref installer pattern (tools/allself/install.command).
