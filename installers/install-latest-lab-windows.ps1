# Install the newest published Open Media Player Lab Windows x64 build.
# Lab is intentionally separate from Stable; this script never falls back to Stable.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64' -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
    throw 'Windows x64 is required.'
}
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$api = 'https://api.github.com/repos/trisanghy/open-media-player/releases?per_page=30'
$headers = @{ 'User-Agent' = 'OpenMediaPlayer-Lab-Installer'; Accept = 'application/vnd.github+json' }
$releases = @(Invoke-RestMethod -UseBasicParsing -Uri $api -Headers $headers |
    Where-Object { $_.prerelease -and -not $_.draft -and ($_.tag_name -like 'nightly-lab-*' -or $_.tag_name -like 'lab-v*') } |
    Sort-Object { [DateTime]$_.published_at } -Descending)
if ($releases.Count -eq 0) { throw 'No published Open Media Player Lab release was found.' }

$release = $releases | Where-Object {
    @($_.assets | Where-Object { $_.name -match '-windows-x64-(setup|portable)\.exe$' }).Count -ge 2 -and
    @($_.assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' }).Count -eq 1
} | Select-Object -First 1
if ($null -eq $release) { throw 'The newest Lab release has no complete Windows x64 package yet.' }

$assets = @($release.assets)
$setup = $assets | Where-Object { $_.name -match '-windows-x64-setup\.exe$' } | Select-Object -First 1
$zip = $assets | Where-Object { $_.name -match '-windows-x64\.zip$' } | Select-Object -First 1
$sums = $assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1
$base = "https://github.com/trisanghy/open-media-player/releases/download/$($release.tag_name)"

$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-lab-' + [Guid]::NewGuid())
New-Item -ItemType Directory -Path $work -Force | Out-Null

function Assert-Sha256([string]$path, [string]$name, [string]$sumPath) {
    $pattern = '^([0-9a-fA-F]{64})\s+\*?' + [regex]::Escape($name) + '$'
    $expected = @(Get-Content -LiteralPath $sumPath | ForEach-Object { if ($_ -match $pattern) { $Matches[1] } })
    if ($expected.Count -ne 1) { throw "No unique SHA-256 entry for $name." }
    $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash
    if ($actual -ne $expected[0]) { throw "SHA-256 mismatch for $name; installation stopped." }
}

try {
    $sumPath = Join-Path $work 'SHA256SUMS.txt'
    Invoke-WebRequest -UseBasicParsing -Uri $sums.browser_download_url -Headers $headers -OutFile $sumPath
    if ($null -ne $setup) {
        $setupPath = Join-Path $work $setup.name
        Invoke-WebRequest -UseBasicParsing -Uri $setup.browser_download_url -Headers $headers -OutFile $setupPath
        Assert-Sha256 $setupPath $setup.name $sumPath
        Start-Process -FilePath $setupPath -Wait
        Write-Host "Installed Open Media Player Lab $($release.tag_name) using $($setup.name)"
        return
    }

    if ($null -eq $zip) { throw 'The Lab release has no setup EXE or Windows ZIP.' }
    $zipPath = Join-Path $work $zip.name
    Invoke-WebRequest -UseBasicParsing -Uri $zip.browser_download_url -Headers $headers -OutFile $zipPath
    Assert-Sha256 $zipPath $zip.name $sumPath
    $destination = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player Lab'
    $stage = "$destination.stage-$([Guid]::NewGuid())"
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    Expand-Archive -LiteralPath $zipPath -DestinationPath $stage
    $exe = @(Get-ChildItem -LiteralPath $stage -Filter 'OpenMediaPlayer.exe' -File -Recurse)
    if ($exe.Count -ne 1) { throw 'The Lab Windows ZIP has an unexpected layout.' }
    if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force }
    Move-Item -LiteralPath $stage -Destination $destination
    Start-Process -FilePath (Join-Path $destination 'OpenMediaPlayer.exe') -WorkingDirectory $destination
    Write-Host "Installed Open Media Player Lab $($release.tag_name) at $destination"
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
