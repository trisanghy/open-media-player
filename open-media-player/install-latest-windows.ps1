# Open Media Player: install/update latest available tested Windows Lab artifact.
$ErrorActionPreference = 'Stop'
if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { throw 'Windows x64 is required.' }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$repo = 'https://api.github.com/repos/trisanghy/open-media-player'
$headers = @{ 'User-Agent' = 'Open-Media-Player-Lab'; Accept = 'application/vnd.github+json' }
$token = $env:GH_TOKEN
if (-not $token) { $token = $env:GITHUB_TOKEN }
if ($token) { $headers.Authorization = "Bearer $token" }
$art = $null
for ($page=1; $page -le 10 -and -not $art; $page++) {
  $list = Invoke-RestMethod -Headers $headers -Uri "$repo/actions/artifacts?per_page=100&page=$page"
  $art = $list.artifacts | Where-Object { -not $_.expired -and $_.name -match '^OpenMediaPlayer-Windows-x64-preview-[0-9a-f]{40}$' -and $_.digest -match '^sha256:[0-9a-f]{64}$' -and $_.workflow_run.head_branch -eq 'experiment/open-media-player-lab' } | Sort-Object created_at -Descending | Select-Object -First 1
  if ($list.artifacts.Count -lt 100) { break }
}
if (-not $art) { throw 'No non-expired verified Windows Lab artifact with SHA-256 is available.' }
Write-Host "Latest available tested Windows preview: $($art.name)"
if (Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue) { throw 'Quit Open Media Player before updating.' }
$work = Join-Path ([IO.Path]::GetTempPath()) ('omp-' + [Guid]::NewGuid())
$dest = Join-Path $env:LOCALAPPDATA 'Programs\Open Media Player'
$stage = "$dest.stage-$([Guid]::NewGuid())"
$backup = "$dest.backup-$([Guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null
try {
  $zip = Join-Path $work 'preview.zip'
  if ($token) { Invoke-WebRequest -UseBasicParsing -Headers $headers -Uri $art.archive_download_url -OutFile $zip }
  else {
    $url = "https://github.com/trisanghy/open-media-player/actions/runs/$($art.workflow_run.id)/artifacts/$($art.id)"
    Start-Process $url
    Write-Host 'Sign in to GitHub in the browser if needed and download the ZIP. No token or extra tool is required.'
    $inputZip = (Read-Host 'Paste the downloaded ZIP file path').Trim().Trim('"')
    if (-not (Test-Path -LiteralPath $inputZip -PathType Leaf)) { throw 'ZIP file not found.' }
    Copy-Item -LiteralPath $inputZip -Destination $zip
  }
  if ((Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToLowerInvariant() -ne $art.digest.Substring(7)) { throw 'SHA-256 mismatch; installation stopped.' }
  Expand-Archive -LiteralPath $zip -DestinationPath $stage
  $exe = Join-Path $stage 'OpenMediaPlayer.exe'
  if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Unexpected artifact layout.' }
  if (Get-Process OpenMediaPlayer -ErrorAction SilentlyContinue) { throw 'Quit Open Media Player before updating.' }
  if (Test-Path -LiteralPath $dest) { Move-Item -LiteralPath $dest -Destination $backup }
  try { Move-Item -LiteralPath $stage -Destination $dest }
  catch { if (Test-Path -LiteralPath $backup) { Move-Item -LiteralPath $backup -Destination $dest }; throw }
  $exe = Join-Path $dest 'OpenMediaPlayer.exe'
  $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Desktop')) 'Open Media Player.lnk'))
  $shortcut.TargetPath = $exe
  $shortcut.WorkingDirectory = $dest
  $shortcut.Save()
  Start-Process -FilePath $exe
  if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
} finally {
  if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
  Remove-Item -LiteralPath $work -Recurse -Force
}
