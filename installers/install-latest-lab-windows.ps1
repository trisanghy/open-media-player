# Open Media Player Lab only. Installs the verified Windows x64 ZIP, not a
# legacy Setup launcher that may download Stable. Works with Windows PowerShell 5.1.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64' -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { throw 'Windows x64 is required.' }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$repo = 'trisanghy/open-media-player'
$headers = @{ 'User-Agent' = 'OpenMediaPlayer-Lab-Installer'; Accept = 'application/vnd.github+json' }
$pattern = '^lab-v(?<version>\d+\.\d+\.\d+(?:\.\d+)?)-[a-f0-9]{8}$'
$candidates = @()
function Read-Release($release) {
    if ($release.draft -or -not $release.prerelease) { return }
    if ($release.tag_name -match $pattern) { $version = $Matches['version'] } else { return }
    $zip = "OpenMediaPlayer-$version-windows-x64.zip"
    $names = @($release.assets | ForEach-Object { $_.name })
    if ($names -contains $zip -and $names -contains 'SHA256SUMS.txt') {
        [PSCustomObject]@{ Tag = $release.tag_name; Version = $version }
    }
}
# The Lab manifest currently describes Mac Nightly; only accept a published
# Windows Lab record if it contains the exact Windows ZIP + checksum.
try {
    $manifest = Invoke-RestMethod -UseBasicParsing -Uri ("https://raw.githubusercontent.com/$repo/updates/omp-lab/update-release.json?nocache=" + [Guid]::NewGuid())
    $candidates = @(Read-Release $manifest)
} catch {}
if (!$candidates.Count) {
    try {
        $releases = @(Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$repo/releases?per_page=100" -Headers $headers)
        $candidates = @($releases | ForEach-Object { Read-Release $_ })
    } catch { Write-Host 'GitHub API unavailable; checking published Lab releases directly.' }
}
if (!$candidates.Count) {
    $htmlPattern = 'href\s*=\s*["'']/' + [regex]::Escape($repo) + '/releases/tag/(?<tag>lab-v(?<version>\d+\.\d+\.\d+(?:\.\d+)?)-[a-f0-9]{8})["'']'
    foreach ($url in @("https://github.com/$repo/releases?q=lab-v", "https://github.com/$repo/releases")) {
        try {
            $html = (Invoke-WebRequest -UseBasicParsing -Uri $url -UserAgent 'Mozilla/5.0').Content
            $candidates += @([regex]::Matches($html,$htmlPattern) | ForEach-Object {
                [PSCustomObject]@{ Tag = $_.Groups['tag'].Value; Version = $_.Groups['version'].Value }
            })
        } catch {}
        if ($candidates.Count) { break }
    }
}
if (!$candidates.Count) { throw 'No complete published Windows Lab release could be discovered. No Stable release was selected.' }
$release = $candidates | Sort-Object { [version]$_.Version } -Descending | Select-Object -First 1
if ($release.Tag -notmatch $pattern) { throw 'Invalid Lab release tag.' }
$name = "OpenMediaPlayer-$($release.Version)-windows-x64.zip"
$base = "https://github.com/$repo/releases/download/$($release.Tag)"
$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-lab-' + [Guid]::NewGuid().ToString('N'))
$destination = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player Lab'
$stage = "$destination.stage-$([Guid]::NewGuid().ToString('N'))"
$backup = "$destination.backup-$([Guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $work,$stage -Force | Out-Null
try {
    $sumPath = Join-Path $work 'SHA256SUMS.txt'
    $zipPath = Join-Path $work $name
    Write-Host "Downloading Open Media Player $($release.Version) Lab..."
    Invoke-WebRequest -UseBasicParsing -Uri "$base/SHA256SUMS.txt" -OutFile $sumPath
    $checksumPattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($name) + '$'
    $expected = @(Get-Content -LiteralPath $sumPath | ForEach-Object { if ($_ -match $checksumPattern) { $Matches[1] } })
    if ($expected.Count -ne 1) { throw "No unique checksum for the Windows Lab ZIP ($name)." }
    Invoke-WebRequest -UseBasicParsing -Uri "$base/$name" -OutFile $zipPath
    if ((Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash -ne $expected[0]) { throw 'SHA-256 mismatch; installation stopped.' }
    Expand-Archive -LiteralPath $zipPath -DestinationPath $stage
    $exe = @(Get-ChildItem -LiteralPath $stage -Filter 'OpenMediaPlayer.exe' -File -Recurse)
    if ($exe.Count -ne 1) { throw 'Unexpected Lab Windows ZIP layout.' }
    $payload = $exe[0].DirectoryName
    $runningPath = Join-Path $destination 'OpenMediaPlayer.exe'
    foreach ($process in @(Get-Process -Name OpenMediaPlayer -ErrorAction SilentlyContinue)) {
        try { $path = $process.Path } catch { continue }
        if ($path -eq $runningPath) {
            if (!$process.CloseMainWindow() -or !$process.WaitForExit(10000)) { throw 'Close the previous Lab player and retry.' }
        }
    }
    if (Test-Path -LiteralPath $destination) { Move-Item -LiteralPath $destination -Destination $backup }
    try {
        Move-Item -LiteralPath $payload -Destination $destination
        $exePath = Join-Path $destination 'OpenMediaPlayer.exe'
        try {
            $desktop = [Environment]::GetFolderPath('Desktop')
            if ($desktop) {
                $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $desktop 'Open Media Player Lab.lnk'))
                $lnk.TargetPath = $exePath
                $lnk.WorkingDirectory = $destination
                $lnk.Save()
            }
        } catch {}
        Start-Process -FilePath $exePath -WorkingDirectory $destination
    } catch {
        if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force }
        if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $destination }
        throw
    }
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue }
    Write-Host "Installed Open Media Player $($release.Version) Lab."
} finally {
    foreach ($directory in @($stage,$work)) { if (Test-Path -LiteralPath $directory) { Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue } }
}
