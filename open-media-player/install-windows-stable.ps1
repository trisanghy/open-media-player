# Installs the latest published Stable Windows x64 ZIP, never a Lab artifact.
$ErrorActionPreference = 'Stop'
$repo = 'trisanghy/open-media-player'
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { throw 'Windows x64 required.' }
if (Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue) { throw 'Quit Open Media Player before updating.' }
$r = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest"
if ($r.draft -or $r.prerelease -or $r.tag_name -notmatch '^v\d+\.\d+\.\d+(\.\d+)?$') { throw 'No Stable release.' }
$a = @($r.assets | Where-Object { $_.name -match '^OpenMediaPlayer-[0-9.]+-windows-x64\.zip$' })
$s = @($r.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' })
if ($a.Count -ne 1 -or $s.Count -ne 1) { throw 'Stable assets missing or ambiguous.' }
$base = "https://github.com/$repo/releases/download/$($r.tag_name)"
if ($a[0].browser_download_url -ne "$base/$($a[0].name)" -or $s[0].browser_download_url -ne "$base/SHA256SUMS.txt") { throw 'Unexpected asset URL.' }
$tmp = Join-Path $env:TEMP ([Guid]::NewGuid().ToString())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $tmp,(Split-Path -Parent $dest) -Force | Out-Null
try {
 $zip = Join-Path $tmp 'app.zip'; $sum = Join-Path $tmp 'SHA256SUMS.txt'
 Invoke-WebRequest -UseBasicParsing $a[0].browser_download_url -OutFile $zip
 Invoke-WebRequest -UseBasicParsing $s[0].browser_download_url -OutFile $sum
 $pattern = '^([a-fA-F0-9]{64})\s+\*?' + [regex]::Escape($a[0].name) + '$'
 $hashes = @(Get-Content -LiteralPath $sum | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
 if ($hashes.Count -ne 1 -or (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -ne $hashes[0]) { throw 'SHA256 mismatch.' }
 Expand-Archive -LiteralPath $zip -DestinationPath $stage
 if (-not (Test-Path -LiteralPath (Join-Path $stage 'OpenMediaPlayer.exe') -PathType Leaf)) { throw 'Unexpected ZIP layout.' }
 if (Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue) { throw 'Quit Open Media Player before updating.' }
 if (Test-Path -LiteralPath $dest) {
  if (-not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf) -or ((Get-Item -LiteralPath $dest).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Refusing to replace unrelated or linked directory.' }
  Move-Item -LiteralPath $dest -Destination $backup
 }
 try { Move-Item -LiteralPath $stage -Destination $dest } catch { if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $dest }; throw }
 $exe = Join-Path $dest 'OpenMediaPlayer.exe'
 $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Open Media Player.lnk'))
 $shortcut.TargetPath = $exe; $shortcut.WorkingDirectory = $dest; $shortcut.Save()
 if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
 Start-Process -FilePath $exe
} finally {
 if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
 Remove-Item -LiteralPath $tmp -Recurse -Force
}
