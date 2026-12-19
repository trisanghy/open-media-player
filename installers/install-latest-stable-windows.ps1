# Install the latest published Stable Open Media Player for Windows x64.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not [Environment]::Is64BitOperatingSystem -or
    $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or
    $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') {
    throw 'Open Media Player Stable currently supports Windows x64 only.'
}

$headers = @{
    'User-Agent' = 'OpenMediaPlayer-Stable-Installer'
    'Accept' = 'application/vnd.github+json'
    'Cache-Control' = 'no-cache'
}
$release = Invoke-RestMethod -Uri 'https://api.github.com/repos/trisanghy/open-media-player/releases/latest' -Headers $headers
if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v\d+\.\d+\.\d+(\.\d+)?$') {
    throw 'No published Stable Open Media Player release is available.'
}

$version = $release.tag_name.Substring(1)
$base = "https://github.com/trisanghy/open-media-player/releases/download/$($release.tag_name)"
$asset = "OpenMediaPlayer-$version-windows-x64.zip"
$package = @($release.assets | Where-Object {
    $_.name -eq $asset -and $_.browser_download_url -eq "$base/$asset" -and $_.size -gt 0
})
$checksum = @($release.assets | Where-Object {
    $_.name -eq 'SHA256SUMS.txt' -and $_.browser_download_url -eq "$base/SHA256SUMS.txt" -and $_.size -gt 0
})
if ($package.Count -ne 1 -or $checksum.Count -ne 1) {
    throw "Stable Windows package or SHA256SUMS.txt is missing from $($release.tag_name)."
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-stable-' + [Guid]::NewGuid().ToString('N'))
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid().ToString('N'))"
$backup = "$dest.backup-$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $work -Force | Out-Null

try {
    $zip = Join-Path $work $asset
    $sum = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$asset" -OutFile $zip
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -OutFile $sum

    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($asset) + '$'
    $match = @(Get-Content -LiteralPath $sum | ForEach-Object {
        if ($_ -match $pattern) { $Matches[1] }
    })
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash
    if ($match.Count -ne 1 -or $actual -ne $match[0]) {
        throw 'SHA-256 mismatch; installation stopped.'
    }

    foreach ($process in @(Get-Process -Name OpenMediaPlayer -ErrorAction SilentlyContinue)) {
        [void]$process.CloseMainWindow()
        if (-not $process.WaitForExit(10000)) {
            throw 'Quit Open Media Player and retry.'
        }
    }

    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Expand-Archive -LiteralPath $zip -DestinationPath $stage -Force
    $stagedExe = Join-Path $stage 'OpenMediaPlayer.exe'
    if (-not (Test-Path -LiteralPath $stagedExe -PathType Leaf)) {
        throw 'The Stable Windows package does not contain OpenMediaPlayer.exe at its root.'
    }

    if (Test-Path -LiteralPath $dest) {
        $old = Get-Item -LiteralPath $dest
        if ($old.Attributes -band [IO.FileAttributes]::ReparsePoint -or
            -not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf)) {
            throw 'Existing Open Media Player destination is unexpected; installation stopped.'
        }
        Move-Item -LiteralPath $dest -Destination $backup
    }

    try {
        Move-Item -LiteralPath $stage -Destination $dest
        $installedExe = Join-Path $dest 'OpenMediaPlayer.exe'
        Start-Process -FilePath $installedExe -WorkingDirectory $dest
    } catch {
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $dest }
        throw
    }

    if (Test-Path -LiteralPath $backup) {
        Remove-Item -LiteralPath $backup -Recurse -Force
    }

    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut(
            (Join-Path $desktop 'Open Media Player.lnk')
        )
        $shortcut.TargetPath = $installedExe
        $shortcut.WorkingDirectory = $dest
        $shortcut.Save()
    } catch {
        Write-Warning "Installed, but desktop shortcut creation failed: $_"
    }

    Write-Host "Installed Stable Open Media Player $version at $dest"
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
