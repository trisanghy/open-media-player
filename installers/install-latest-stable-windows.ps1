# Install the latest published Stable Open Media Player for Windows x64.
# This is a per-user install: it does not require Administrator rights.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64' -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    throw 'Windows x64 is required.'
}
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$api = 'https://api.github.com/repos/trisanghy/open-media-player/releases/latest'
$headers = @{ 'User-Agent' = 'OpenMediaPlayer-Stable-Installer'; Accept = 'application/vnd.github+json' }
$release = $null
try {
    $release = Invoke-RestMethod -UseBasicParsing -Uri $api -Headers $headers
} catch {
    if ($_.Exception.Message -notmatch 'rate limit|API rate limit|403') { throw }
    Write-Warning 'GitHub API rate limit reached; resolving the latest Stable release page instead.'
    $latestPage = Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/trisanghy/open-media-player/releases/latest'
    $latestUri = $latestPage.BaseResponse.ResponseUri.AbsoluteUri.TrimEnd('/')
    $tag = $latestUri.Substring($latestUri.LastIndexOf('/') + 1)
    if ($tag -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?
$setupName = "OpenMediaPlayer-$version-windows-x64-setup.exe"
$zipName = "OpenMediaPlayer-$version-windows-x64.zip"
$setup = @($assets | Where-Object { $_.name -eq $setupName -and $_.browser_download_url -eq "$base/$setupName" })
$zip = @($assets | Where-Object { $_.name -eq $zipName -and $_.browser_download_url -eq "$base/$zipName" })
$checksums = @($assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' -and $_.browser_download_url -eq "$base/SHA256SUMS.txt" })
if ($checksums.Count -ne 1) { throw "Stable $version has no verified SHA256SUMS.txt asset." }
if ($setup.Count -ne 1 -and $zip.Count -ne 1) { throw "Stable $version has neither the setup EXE nor the Windows ZIP asset." }

function Stop-OpenMediaPlayer {
    $running = @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)
    foreach ($process in $running) {
        if (-not $process.HasExited) {
            try { [void]$process.CloseMainWindow() } catch { }
        }
    }
    $deadline = (Get-Date).AddSeconds(15)
    do {
        $remaining = @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) { return }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)
    foreach ($process in $remaining) {
        try { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Start-Sleep -Milliseconds 500
    if (@(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue).Count -gt 0) {
        throw 'Open Media Player could not be closed for the update.'
    }
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-stable-' + [Guid]::NewGuid())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null

function Assert-Sha256([string]$path, [string]$name, [string]$sumPath) {
    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($name) + '$'
    $expected = @(Get-Content -LiteralPath $sumPath | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($expected.Count -ne 1) { throw "No unique SHA-256 entry for $name." }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
    if ($actual -ne $expected[0]) { throw "SHA-256 mismatch for $name; installation stopped." }
}

try {
    $sum = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -Headers $headers -OutFile $sum
    if ($setup.Count -eq 1) {
        # The setup EXE performs the same verified per-user install without requiring an admin prompt.
        $installer = Join-Path $work $setupName
        Invoke-WebRequest -UseBasicParsing -Uri $setup[0].browser_download_url -Headers $headers -OutFile $installer
        Assert-Sha256 $installer $setupName $sum
        Stop-OpenMediaPlayer
        Start-Process -FilePath $installer -Wait
        $installedExe = Join-Path $dest 'OpenMediaPlayer.exe'
        if (Test-Path -LiteralPath $installedExe -PathType Leaf) {
            Start-Process -FilePath $installedExe -WorkingDirectory $dest
        } else {
            Write-Warning 'Setup completed, but OpenMediaPlayer.exe was not found for automatic relaunch.'
        }
        Write-Host "Installed Stable Open Media Player $version using $setupName"
        return
    }

    # Compatibility path for older Stable releases that predate the setup EXE.
    $archive = Join-Path $work $zipName
    Invoke-WebRequest -UseBasicParsing -Uri $zip[0].browser_download_url -Headers $headers -OutFile $archive
    Assert-Sha256 $archive $zipName $sum
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Expand-Archive -LiteralPath $archive -DestinationPath $stage
    $exeCandidates = @(Get-ChildItem -LiteralPath $stage -Filter 'OpenMediaPlayer.exe' -File -Recurse)
    if ($exeCandidates.Count -ne 1) { throw 'The Windows package does not contain one OpenMediaPlayer.exe.' }
    if (Test-Path -LiteralPath $dest) {
        $old = Get-Item -LiteralPath $dest
        if (($old.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf)) {
            throw 'Unexpected existing destination.'
        }
    }
    Stop-OpenMediaPlayer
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
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
) {
        throw 'Could not resolve the latest Stable release tag.'
    }
    $release = [pscustomobject]@{
        draft = $false
        prerelease = $false
        tag_name = $tag
        assets = @()
    }
}
if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?
$setupName = "OpenMediaPlayer-$version-windows-x64-setup.exe"
$zipName = "OpenMediaPlayer-$version-windows-x64.zip"
$setup = @($assets | Where-Object { $_.name -eq $setupName -and $_.browser_download_url -eq "$base/$setupName" })
$zip = @($assets | Where-Object { $_.name -eq $zipName -and $_.browser_download_url -eq "$base/$zipName" })
$checksums = @($assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' -and $_.browser_download_url -eq "$base/SHA256SUMS.txt" })
if ($checksums.Count -ne 1) { throw "Stable $version has no verified SHA256SUMS.txt asset." }
if ($setup.Count -ne 1 -and $zip.Count -ne 1) { throw "Stable $version has neither the setup EXE nor the Windows ZIP asset." }

function Stop-OpenMediaPlayer {
    $running = @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)
    foreach ($process in $running) {
        if (-not $process.HasExited) {
            try { [void]$process.CloseMainWindow() } catch { }
        }
    }
    $deadline = (Get-Date).AddSeconds(15)
    do {
        $remaining = @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) { return }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)
    foreach ($process in $remaining) {
        try { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Start-Sleep -Milliseconds 500
    if (@(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue).Count -gt 0) {
        throw 'Open Media Player could not be closed for the update.'
    }
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-stable-' + [Guid]::NewGuid())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null

function Assert-Sha256([string]$path, [string]$name, [string]$sumPath) {
    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($name) + '$'
    $expected = @(Get-Content -LiteralPath $sumPath | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($expected.Count -ne 1) { throw "No unique SHA-256 entry for $name." }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
    if ($actual -ne $expected[0]) { throw "SHA-256 mismatch for $name; installation stopped." }
}

try {
    $sum = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -Headers $headers -OutFile $sum
    if ($setup.Count -eq 1) {
        # The setup EXE performs the same verified per-user install without requiring an admin prompt.
        $installer = Join-Path $work $setupName
        Invoke-WebRequest -UseBasicParsing -Uri $setup[0].browser_download_url -Headers $headers -OutFile $installer
        Assert-Sha256 $installer $setupName $sum
        Stop-OpenMediaPlayer
        Start-Process -FilePath $installer -Wait
        $installedExe = Join-Path $dest 'OpenMediaPlayer.exe'
        if (Test-Path -LiteralPath $installedExe -PathType Leaf) {
            Start-Process -FilePath $installedExe -WorkingDirectory $dest
        } else {
            Write-Warning 'Setup completed, but OpenMediaPlayer.exe was not found for automatic relaunch.'
        }
        Write-Host "Installed Stable Open Media Player $version using $setupName"
        return
    }

    # Compatibility path for older Stable releases that predate the setup EXE.
    $archive = Join-Path $work $zipName
    Invoke-WebRequest -UseBasicParsing -Uri $zip[0].browser_download_url -Headers $headers -OutFile $archive
    Assert-Sha256 $archive $zipName $sum
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Expand-Archive -LiteralPath $archive -DestinationPath $stage
    $exeCandidates = @(Get-ChildItem -LiteralPath $stage -Filter 'OpenMediaPlayer.exe' -File -Recurse)
    if ($exeCandidates.Count -ne 1) { throw 'The Windows package does not contain one OpenMediaPlayer.exe.' }
    if (Test-Path -LiteralPath $dest) {
        $old = Get-Item -LiteralPath $dest
        if (($old.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf)) {
            throw 'Unexpected existing destination.'
        }
    }
    Stop-OpenMediaPlayer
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
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
) {
    throw 'GitHub did not return a published Stable release.'
}

$version = $release.tag_name.Substring(1)
$base = "https://github.com/trisanghy/open-media-player/releases/download/$($release.tag_name)"
if (@($release.assets).Count -eq 0) {
    $release.assets = @(
        [pscustomobject]@{ name = "OpenMediaPlayer-$version-windows-x64-setup.exe"; browser_download_url = "$base/OpenMediaPlayer-$version-windows-x64-setup.exe" }
        [pscustomobject]@{ name = "OpenMediaPlayer-$version-windows-x64.zip"; browser_download_url = "$base/OpenMediaPlayer-$version-windows-x64.zip" }
        [pscustomobject]@{ name = 'SHA256SUMS.txt'; browser_download_url = "$base/SHA256SUMS.txt" }
    )
}
$assets = @($release.assets)
$setupName = "OpenMediaPlayer-$version-windows-x64-setup.exe"
$zipName = "OpenMediaPlayer-$version-windows-x64.zip"
$setup = @($assets | Where-Object { $_.name -eq $setupName -and $_.browser_download_url -eq "$base/$setupName" })
$zip = @($assets | Where-Object { $_.name -eq $zipName -and $_.browser_download_url -eq "$base/$zipName" })
$checksums = @($assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' -and $_.browser_download_url -eq "$base/SHA256SUMS.txt" })
if ($checksums.Count -ne 1) { throw "Stable $version has no verified SHA256SUMS.txt asset." }
if ($setup.Count -ne 1 -and $zip.Count -ne 1) { throw "Stable $version has neither the setup EXE nor the Windows ZIP asset." }

function Stop-OpenMediaPlayer {
    $running = @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)
    foreach ($process in $running) {
        if (-not $process.HasExited) {
            try { [void]$process.CloseMainWindow() } catch { }
        }
    }
    $deadline = (Get-Date).AddSeconds(15)
    do {
        $remaining = @(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) { return }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)
    foreach ($process in $remaining) {
        try { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Start-Sleep -Milliseconds 500
    if (@(Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue).Count -gt 0) {
        throw 'Open Media Player could not be closed for the update.'
    }
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-stable-' + [Guid]::NewGuid())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null

function Assert-Sha256([string]$path, [string]$name, [string]$sumPath) {
    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($name) + '$'
    $expected = @(Get-Content -LiteralPath $sumPath | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($expected.Count -ne 1) { throw "No unique SHA-256 entry for $name." }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
    if ($actual -ne $expected[0]) { throw "SHA-256 mismatch for $name; installation stopped." }
}

try {
    $sum = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -Headers $headers -OutFile $sum
    if ($setup.Count -eq 1) {
        # The setup EXE performs the same verified per-user install without requiring an admin prompt.
        $installer = Join-Path $work $setupName
        Invoke-WebRequest -UseBasicParsing -Uri $setup[0].browser_download_url -Headers $headers -OutFile $installer
        Assert-Sha256 $installer $setupName $sum
        Stop-OpenMediaPlayer
        Start-Process -FilePath $installer -Wait
        $installedExe = Join-Path $dest 'OpenMediaPlayer.exe'
        if (Test-Path -LiteralPath $installedExe -PathType Leaf) {
            Start-Process -FilePath $installedExe -WorkingDirectory $dest
        } else {
            Write-Warning 'Setup completed, but OpenMediaPlayer.exe was not found for automatic relaunch.'
        }
        Write-Host "Installed Stable Open Media Player $version using $setupName"
        return
    }

    # Compatibility path for older Stable releases that predate the setup EXE.
    $archive = Join-Path $work $zipName
    Invoke-WebRequest -UseBasicParsing -Uri $zip[0].browser_download_url -Headers $headers -OutFile $archive
    Assert-Sha256 $archive $zipName $sum
    New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
    Expand-Archive -LiteralPath $archive -DestinationPath $stage
    $exeCandidates = @(Get-ChildItem -LiteralPath $stage -Filter 'OpenMediaPlayer.exe' -File -Recurse)
    if ($exeCandidates.Count -ne 1) { throw 'The Windows package does not contain one OpenMediaPlayer.exe.' }
    if (Test-Path -LiteralPath $dest) {
        $old = Get-Item -LiteralPath $dest
        if (($old.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not (Test-Path -LiteralPath (Join-Path $dest 'OpenMediaPlayer.exe') -PathType Leaf)) {
            throw 'Unexpected existing destination.'
        }
    }
    Stop-OpenMediaPlayer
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
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
