<#
.SYNOPSIS
  Installs the AltLedger addon for WoW Forever and starts AltLedger Sync.

.DESCRIPTION
  1. Finds your WoW Forever folder (or use -WowPath).
  2. Copies the AltLedger addon into _forever_\Interface\AddOns.
  3. Adds an "AltLedger Sync" shortcut to your Windows Startup folder, so the
     sync starts hidden each time you sign in to Windows (skip with -NoStartup).
  4. Starts the sync now.

  Website upload (optional): add -UploadUrl and -UploadToken once, and the sync
  sends every change to your AltLedger website. They are saved in
  %APPDATA%\AltLedger\upload.json, so later versions keep using them.
  -NoUpload turns the website upload off again.

  Run it again any time to update the addon. Use -Uninstall to stop the sync and
  remove the Startup shortcut.
#>
[CmdletBinding()]
param(
  [string]$WowPath = '',
  [switch]$NoStartup,
  [switch]$Uninstall,
  [string]$UploadUrl = '',
  [string]$UploadToken = '',
  [switch]$NoUpload
)

$ErrorActionPreference = 'Stop'
$here       = Split-Path -Parent $MyInvocation.MyCommand.Path
$syncScript = Join-Path $here 'AltLedgerSync.ps1'
$configFile = Join-Path $here 'AltLedgerSync.config.json'
$shortcut   = Join-Path ([Environment]::GetFolderPath('Startup')) 'AltLedger Sync.lnk'
$psExe      = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$syncArgs   = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$syncScript`""

function Stop-Sync {
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
    Where-Object { $_.CommandLine -and $_.CommandLine -like '*AltLedgerSync.ps1*' -and $_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if ($Uninstall) {
  Stop-Sync
  if (Test-Path -LiteralPath $shortcut) { Remove-Item -LiteralPath $shortcut -Force }
  Write-Host 'AltLedger Sync stopped and removed from Startup.'
  Write-Host 'To remove the addon too, delete the AltLedger folder in _forever_\Interface\AddOns.'
  exit 0
}

$forever = & $syncScript -WowPath $WowPath -PrintPath
if (-not $forever) {
  Write-Host 'Could not find your WoW Forever folder.' -ForegroundColor Yellow
  Write-Host 'Run this again with the path, for example:'
  Write-Host '  .\Install-AltLedger.ps1 -WowPath "D:\Games\World of Warcraft\_forever_"'
  exit 1
}
$forever = [string]$forever
Write-Host "WoW Forever folder: $forever"

# 1. Addon
$addons = Join-Path $forever 'Interface\AddOns'
$dest = Join-Path $addons 'AltLedger'
New-Item -ItemType Directory -Path $addons -Force | Out-Null
if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
Copy-Item -LiteralPath (Join-Path $here 'AltLedger') -Destination $dest -Recurse
Write-Host "Addon copied to $dest"

# 2. Remember the folder for the sync
@{ WowPath = $forever } | ConvertTo-Json | Set-Content -LiteralPath $configFile -Encoding UTF8

# 3. Website upload settings (kept outside this folder so new versions reuse them)
$uploadDir  = Join-Path $env:APPDATA 'AltLedger'
$uploadFile = Join-Path $uploadDir 'upload.json'
if ($NoUpload) {
  if (Test-Path -LiteralPath $uploadFile) { Remove-Item -LiteralPath $uploadFile -Force }
  Write-Host 'Website upload: off'
} elseif ($UploadUrl -or $UploadToken) {
  if (-not ($UploadUrl -and $UploadToken)) {
    Write-Host 'Website upload needs both -UploadUrl and -UploadToken. Skipped it for now.' -ForegroundColor Yellow
  } else {
    $UploadUrl = $UploadUrl.Trim()
    if ($UploadUrl -notmatch '^https://') { $UploadUrl = 'https://' + ($UploadUrl -replace '^[a-z]+://', '') }
    if ($UploadUrl -notmatch '/api/upload$') { $UploadUrl = $UploadUrl.TrimEnd('/') + '/api/upload' }
    New-Item -ItemType Directory -Path $uploadDir -Force | Out-Null
    @{ UploadUrl = $UploadUrl; UploadToken = $UploadToken.Trim() } | ConvertTo-Json | Set-Content -LiteralPath $uploadFile -Encoding UTF8
    Write-Host "Website upload: on, to $UploadUrl" -ForegroundColor Green
  }
} elseif (Test-Path -LiteralPath $uploadFile) {
  try { Write-Host ("Website upload: on, to " + (Get-Content -LiteralPath $uploadFile -Raw | ConvertFrom-Json).UploadUrl) } catch { }
} else {
  Write-Host 'Website upload: off (add -UploadUrl and -UploadToken to turn it on)'
}

# 4. Startup shortcut
if (-not $NoStartup) {
  $ws = New-Object -ComObject WScript.Shell
  $lnk = $ws.CreateShortcut($shortcut)
  $lnk.TargetPath = $psExe
  $lnk.Arguments = $syncArgs
  $lnk.WorkingDirectory = $here
  $lnk.WindowStyle = 7
  $lnk.Description = 'Shares AltLedger data between your WoW Forever accounts'
  $lnk.Save()
  Write-Host "Startup shortcut added: $shortcut"
}

# 5. Start (or restart) the sync now
Stop-Sync
Start-Process -FilePath $psExe -ArgumentList $syncArgs -WindowStyle Hidden
Start-Sleep -Seconds 8
$logFile = Join-Path $here 'AltLedgerSync.log'
$running = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" |
  Where-Object { $_.CommandLine -and $_.CommandLine -like '*AltLedgerSync.ps1*' -and $_.ProcessId -ne $PID }
if ($running) {
  Write-Host 'AltLedger Sync is running in the background.' -ForegroundColor Green
} else {
  Write-Host 'AltLedger Sync did not stay running. The end of its log is below.' -ForegroundColor Yellow
}
Write-Host "Its log is $logFile"
if (Test-Path -LiteralPath $logFile) { Get-Content -LiteralPath $logFile -Tail 8 | ForEach-Object { Write-Host "  $_" } }
