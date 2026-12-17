# Install latest published Stable Windows x64 ZIP.
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { throw 'Windows x64 is required.' }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/trisanghy/open-media-player/releases/latest' -Headers @{ 'User-Agent' = 'OpenMediaPlayer-Stable-Installer'; Accept = 'application/vnd.github+json' }
if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?
$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-stable-' + [Guid]::NewGuid())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $zip = Join-Path $work $asset
    $sum = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$asset" -OutFile $zip
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -OutFile $sum
    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($asset) + '$'
    $match = @(Get-Content -LiteralPath $sum | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($match.Count -ne 1 -or (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -ne $match[0]) { throw 'SHA-256 mismatch; installation stopped.' }
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Expand-Archive -LiteralPath $zip -DestinationPath $stage
    $exe = Join-Path $stage 'OpenMediaPlayer.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Unexpected package layout.' }
    if (Test-Path -LiteralPath $dest) {
        $old = Get-Item -LiteralPath $dest
        if ($old.Attributes -band [IO.FileAttributes]::ReparsePoint -or -not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf)) { throw 'Unexpected existing destination.' }
    }
    foreach ($p in @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)) {
        [void]$p.CloseMainWindow()
        if (-not $p.WaitForExit(10000)) { throw 'Quit Open Media Player and retry.' }
    }
    if (Test-Path -LiteralPath $dest) { Move-Item -LiteralPath $dest -Destination $backup }
    try {
        Move-Item -LiteralPath $stage -Destination $dest
        $exe = Join-Path $dest 'OpenMediaPlayer.exe'
        Start-Process -FilePath $exe -WorkingDirectory $dest
    } catch {
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $dest }
        throw
    }
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
    try {
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Open Media Player.lnk'))
        $shortcut.TargetPath = $exe
        $shortcut.WorkingDirectory = $dest
        $shortcut.Save()
    } catch { Write-Warning "Installed, but desktop shortcut creation failed: $_" }
    Write-Host "Installed Stable Open Media Player $version at $dest"
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Remove-Item -LiteralPath $work -Recurse -Force
}
) { throw 'Unexpected Stable release.' }
$version = $release.tag_name.Substring(1)
$base = "https://github.com/trisanghy/open-media-player/releases/download/$($release.tag_name)"
$asset = "OpenMediaPlayer-$version-windows-x64.zip"
$packages = @($release.assets | Where-Object { $_.name -eq $asset -and $_.browser_download_url -eq "$base/$asset" })
$checksums = @($release.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' -and $_.browser_download_url -eq "$base/SHA256SUMS.txt" })
if ($packages.Count -ne 1 -or $checksums.Count -ne 1) { throw 'Stable Windows x64 ZIP or checksum unavailable.' }
$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-stable-' + [Guid]::NewGuid())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
    $zip = Join-Path $work $asset
    $sum = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$asset" -OutFile $zip
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -OutFile $sum
    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($asset) + '$'
    $match = @(Get-Content -LiteralPath $sum | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($match.Count -ne 1 -or (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash -ne $match[0]) { throw 'SHA-256 mismatch; installation stopped.' }
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Expand-Archive -LiteralPath $zip -DestinationPath $stage
    $exe = Join-Path $stage 'OpenMediaPlayer.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Unexpected package layout.' }
    if (Test-Path -LiteralPath $dest) {
        $old = Get-Item -LiteralPath $dest
        if ($old.Attributes -band [IO.FileAttributes]::ReparsePoint -or -not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf)) { throw 'Unexpected existing destination.' }
    }
    foreach ($p in @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)) {
        [void]$p.CloseMainWindow()
        if (-not $p.WaitForExit(10000)) { throw 'Quit Open Media Player and retry.' }
    }
    if (Test-Path -LiteralPath $dest) { Move-Item -LiteralPath $dest -Destination $backup }
    try {
        Move-Item -LiteralPath $stage -Destination $dest
        $exe = Join-Path $dest 'OpenMediaPlayer.exe'
        Start-Process -FilePath $exe -WorkingDirectory $dest
    } catch {
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $dest }
        throw
    }
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
    try {
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Open Media Player.lnk'))
        $shortcut.TargetPath = $exe
        $shortcut.WorkingDirectory = $dest
        $shortcut.Save()
    } catch { Write-Warning "Installed, but desktop shortcut creation failed: $_" }
    Write-Host "Installed Open Media Player 0.10.2 at $dest"
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    Remove-Item -LiteralPath $work -Recurse -Force
}
