<#
.SYNOPSIS
  AltLedger Sync: shares AltLedger addon data between all of your WoW Forever accounts.

.DESCRIPTION
  Each account keeps its own file:
    <WoW>\_forever_\WTF\Account\<ACCOUNT>\SavedVariables\AltLedger.lua
  The game rewrites that file when you log out or type /reload. This script checks
  every few seconds, and when a file changes it merges the characters from every
  account and writes the full list into each account's file as AltLedgerShared.
  Your next login on any account then shows every character.

  If %APPDATA%\AltLedger\upload.json holds an UploadUrl and UploadToken (the
  installer writes it with -UploadUrl and -UploadToken), it also sends the merged
  list to your AltLedger website whenever a character changes. If the site can't
  be reached it tries again every minute. The in-game sync never waits on it.

  It only ever changes the AltLedgerShared line. AltLedgerDB and AltLedgerExport
  belong to the game and are left exactly as the game wrote them.

.PARAMETER WowPath
  Optional. The _forever_ folder (or the World of Warcraft folder that holds it).
  Normally found automatically, or read from AltLedgerSync.config.json.

.PARAMETER Once
  Sync one time and exit, instead of running in the background.

.PARAMETER PrintPath
  Print the WoW Forever folder it finds, then exit.
#>
[CmdletBinding()]
param(
  [string]$WowPath = '',
  [switch]$Once,
  [switch]$PrintPath,
  [int]$PollSeconds = 1
)

$ErrorActionPreference = 'Stop'
$ScriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigFile  = Join-Path $ScriptDir 'AltLedgerSync.config.json'
$LogFile     = Join-Path $ScriptDir 'AltLedgerSync.log'
$AllJsonFile = Join-Path $ScriptDir 'AltLedger-AllCharacters.json'
$Utf8NoBom   = New-Object System.Text.UTF8Encoding($false)
$SvName      = 'AltLedger.lua'
$UploadFile  = Join-Path $env:APPDATA 'AltLedger\upload.json'

# Website upload state
$script:UploadedItems  = $null   # characters last sent to the website
$script:PendingBody    = $null   # body waiting to be sent (after a failure)
$script:PendingItems   = $null
$script:PendingCount   = 0
$script:NextUploadTry  = [DateTime]::MinValue
$script:LastUploadErr  = ''
$script:LastUploadErrAt = [DateTime]::MinValue

function Write-Log([string]$Message) {
  $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
  try {
    if ((Test-Path -LiteralPath $LogFile) -and ((Get-Item -LiteralPath $LogFile).Length -gt 1MB)) {
      Move-Item -LiteralPath $LogFile -Destination "$LogFile.old" -Force
    }
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
  } catch { }
  if (-not $PrintPath) { Write-Host $line }
}

# ---------------------------------------------------------------------------
# Finding the WoW Forever folder
# ---------------------------------------------------------------------------
function Test-ForeverFolder([string]$Path) {
  if (-not $Path) { return $false }
  if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
  return ((Test-Path -LiteralPath (Join-Path $Path 'WTF')) -or (Test-Path -LiteralPath (Join-Path $Path 'Interface')))
}

function Find-ForeverPath([string]$Given) {
  $candidates = New-Object System.Collections.Generic.List[string]
  if ($Given) {
    $candidates.Add($Given)
    $candidates.Add((Join-Path $Given '_forever_'))
  }
  if (Test-Path -LiteralPath $ConfigFile) {
    try {
      $cfg = Get-Content -LiteralPath $ConfigFile -Raw | ConvertFrom-Json
      if ($cfg.WowPath) { $candidates.Add([string]$cfg.WowPath) }
    } catch { }
  }
  foreach ($key in @('HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft',
                     'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft')) {
    try {
      $ip = (Get-ItemProperty -Path $key -ErrorAction Stop).InstallPath
      if ($ip) {
        $root = Split-Path -Parent ([string]$ip).TrimEnd('\')
        $candidates.Add((Join-Path $root '_forever_'))
      }
    } catch { }
  }
  foreach ($drive in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
    foreach ($sub in @('Program Files (x86)\World of Warcraft', 'Program Files\World of Warcraft',
                       'World of Warcraft', 'Games\World of Warcraft', 'Battle.net\World of Warcraft')) {
      $candidates.Add((Join-Path (Join-Path $drive.Root $sub) '_forever_'))
    }
  }
  foreach ($c in $candidates) {
    if (Test-ForeverFolder $c) { return (Resolve-Path -LiteralPath $c).ProviderPath }
  }
  return $null
}

# ---------------------------------------------------------------------------
# Reading and writing AltLedger.lua
# ---------------------------------------------------------------------------
function Get-AccountDirs([string]$Forever) {
  $root = Join-Path $Forever 'WTF\Account'
  if (-not (Test-Path -LiteralPath $root)) { return @() }
  return @(Get-ChildItem -LiteralPath $root -Directory | Where-Object {
    $_.Name -ne 'SavedVariables' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'SavedVariables'))
  })
}

function Get-FileStamp([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path)) { return 'none' }
  $i = Get-Item -LiteralPath $Path
  return '{0}|{1}' -f $i.LastWriteTimeUtc.Ticks, $i.Length
}

function Get-Signature($Dirs) {
  $parts = foreach ($d in $Dirs) {
    $f = Join-Path $d.FullName "SavedVariables\$SvName"
    '{0}|{1}' -f $f, (Get-FileStamp $f)
  }
  return ($parts -join "`n")
}

# Returns the text inside   Name = "..."   (one line), with Lua escapes undone.
function Get-LuaStringVar([string]$Text, [string]$Name) {
  if (-not $Text) { return $null }
  $m = [regex]::Match($Text, '(?m)^' + [regex]::Escape($Name) + '\s*=\s*"([^\r\n]*)"[ \t]*\r?$')
  if (-not $m.Success) { return $null }
  return [regex]::Replace($m.Groups[1].Value, '\\(["\\])', '$1')
}

function Get-CleanName([string]$Name) {
  return ($Name -replace '[^A-Za-z0-9 #_\-]', '_')
}

function Read-Export([string]$Text) {
  $result = [pscustomobject]@{ Label = $null; Records = @() }
  $s = Get-LuaStringVar $Text 'AltLedgerExport'
  if (-not $s) { return $result }
  $parts = $s.Split([char]'^')
  $head = $parts[0].Split([char]'~')
  if ($head[0] -ne 'ALX1') { return $result }
  if ($head.Length -gt 1 -and $head[1].Trim()) { $result.Label = $head[1].Trim() }
  $records = New-Object System.Collections.Generic.List[object]
  for ($i = 1; $i -lt $parts.Length; $i++) {
    $f = $parts[$i].Split([char[]]@('~'), 3)
    if ($f.Length -eq 3 -and $f[0]) {
      $t = 0.0
      [void][double]::TryParse($f[1], [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$t)
      $records.Add([pscustomobject]@{ Key = $f[0]; Time = [long]$t; Json = $f[2] })
    }
  }
  $result.Records = $records
  return $result
}

function Write-SharedVar([string]$File, [string]$Text, [string]$Stamp, [string]$Shared) {
  $line = 'AltLedgerShared = "' + $Shared.Replace('\', '\\').Replace('"', '\"') + '"'
  if ($null -eq $Text) { $Text = '' }
  $nl = "`n"
  if ($Text.Contains("`r`n")) { $nl = "`r`n" }
  $re = New-Object System.Text.RegularExpressions.Regex('(?m)^AltLedgerShared\s*=[^\r\n]*')
  if ($re.IsMatch($Text)) {
    $new = $re.Replace($Text, $line.Replace('$', '$$'), 1)
  } else {
    if ($Text.Length -gt 0 -and -not $Text.EndsWith("`n")) { $Text += $nl }
    $new = $Text + $line + $nl
  }

  $tmp = "$File.altledger-tmp"
  [System.IO.File]::WriteAllText($tmp, $new, $Utf8NoBom)
  try {
    # The game may have saved the file since we read it. If so, leave it alone;
    # the next check picks up the new version.
    if ((Get-FileStamp $File) -ne $Stamp) { return $false }
    if (Test-Path -LiteralPath $File) {
      # Fails if the game has the file open right now.
      $fs = [System.IO.File]::Open($File, 'Open', 'ReadWrite', 'None')
      $fs.Close()
      try {
        [System.IO.File]::Replace($tmp, $File, [NullString]::Value)
      } catch {
        Copy-Item -LiteralPath $tmp -Destination $File -Force
      }
    } else {
      [System.IO.File]::Move($tmp, $File)
    }
    return $true
  } finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
  }
}

# ---------------------------------------------------------------------------
# Website upload
# ---------------------------------------------------------------------------
function Get-UploadSettings {
  if (-not (Test-Path -LiteralPath $UploadFile)) { return $null }
  try {
    $u = Get-Content -LiteralPath $UploadFile -Raw | ConvertFrom-Json
    if ($u.UploadUrl -and $u.UploadToken) { return $u }
  } catch { }
  return $null
}

function Send-Upload {
  $settings = Get-UploadSettings
  if (-not $settings -or -not $script:PendingBody) { $script:PendingBody = $null; return }
  $url = [string]$settings.UploadUrl
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $bytes = $Utf8NoBom.GetBytes($script:PendingBody)
    $headers = @{ Authorization = 'Bearer ' + [string]$settings.UploadToken }
    $null = Invoke-RestMethod -Method Post -Uri $url -Headers $headers -Body $bytes `
      -ContentType 'application/json; charset=utf-8' -TimeoutSec 30 -UseBasicParsing
    $script:UploadedItems = $script:PendingItems
    $script:PendingBody = $null
    $script:LastUploadErr = ''
    Write-Log ("Uploaded {0} characters to {1}" -f $script:PendingCount, ([Uri]$url).Host)
  } catch {
    $msg = $_.Exception.Message
    try {
      $resp = $_.Exception.Response
      if ($resp) {
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
        $detail = $reader.ReadToEnd()
        if ($detail) { $msg = "$msg $detail" }
      }
    } catch { }
    $script:NextUploadTry = (Get-Date).AddSeconds(60)
    # Log a failure once, then at most every 30 minutes while it keeps failing.
    if ($msg -ne $script:LastUploadErr -or ((Get-Date) - $script:LastUploadErrAt).TotalMinutes -ge 30) {
      Write-Log "Website upload failed, will retry every minute: $msg"
      $script:LastUploadErr = $msg
      $script:LastUploadErrAt = Get-Date
    }
  }
}

function Queue-Upload([string]$Body, [string]$Items, [int]$Count) {
  if (-not (Get-UploadSettings)) { return }
  # Only send when a character changed since the last good upload.
  if ($Items -ceq $script:UploadedItems) { $script:PendingBody = $null; return }
  $script:PendingBody = $Body
  $script:PendingItems = $Items
  $script:PendingCount = $Count
  Send-Upload
}

# ---------------------------------------------------------------------------
# One sync pass
# ---------------------------------------------------------------------------
function Invoke-Sync([string]$Forever) {
  $dirs = @(Get-AccountDirs $Forever)
  if ($dirs.Count -eq 0) {
    Write-Log "No account folders yet under $Forever\WTF\Account. Log in once, then log out."
    return
  }

  $accounts = New-Object System.Collections.Generic.List[object]
  $byKey = @{}
  $used = @{}
  foreach ($d in $dirs) {
    $file = Join-Path $d.FullName "SavedVariables\$SvName"
    $stamp = Get-FileStamp $file
    $text = $null
    if ($stamp -ne 'none') { $text = [System.IO.File]::ReadAllText($file, $Utf8NoBom) }
    $export = Read-Export $text
    $name = Get-CleanName $d.Name
    if ($export.Label) { $name = Get-CleanName $export.Label }
    if ($used.ContainsKey($name)) { $name = $name + '-' + (Get-CleanName $d.Name) }
    $used[$name] = $true
    $accounts.Add([pscustomobject]@{ Folder = $d.Name; File = $file; Stamp = $stamp; Text = $text; Name = $name })
    foreach ($r in $export.Records) {
      $old = $byKey[$r.Key]
      if (-not $old -or $r.Time -gt $old.Time) {
        $byKey[$r.Key] = [pscustomobject]@{ Key = $r.Key; Time = $r.Time; Account = $name; Json = $r.Json }
      }
    }
  }

  $sorted = @($byKey.Values | Sort-Object -Property Key)
  $body = (@($sorted | ForEach-Object { $_.Key + '~' + $_.Time + '~' + $_.Account + '~' + $_.Json })) -join '^'
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

  $written = 0
  $skipped = 0
  foreach ($a in $accounts) {
    $existing = Get-LuaStringVar $a.Text 'AltLedgerShared'
    if ($existing) {
      $idx = $existing.IndexOf('^')
      if ($idx -ge 0) { $exHead = $existing.Substring(0, $idx); $exBody = $existing.Substring($idx + 1) }
      else { $exHead = $existing; $exBody = '' }
      $exParts = $exHead.Split([char]'~')
      if ($exParts.Length -ge 3 -and $exParts[2] -ceq $a.Name -and $exBody -ceq $body) { continue }
    }
    $shared = "ALS1~$now~" + $a.Name
    if ($body) { $shared += '^' + $body }
    if (Write-SharedVar -File $a.File -Text $a.Text -Stamp $a.Stamp -Shared $shared) {
      $written++
    } else {
      Write-Log "Skipped $($a.Folder) for now: the game saved it while syncing. Will retry."
      $skipped++
    }
  }

  # The same data as one JSON file, for the website and anything else.
  $items = @($sorted | ForEach-Object {
    '{"key":"' + $_.Key + '","account":"' + $_.Account + '","lastUpdate":' + $_.Time + ',"data":' + $_.Json + '}'
  }) -join ','
  $allJson = '{"syncTime":' + $now + ',"characters":[' + $items + ']}'
  try { [System.IO.File]::WriteAllText($AllJsonFile, $allJson, $Utf8NoBom) } catch { }
  if ($sorted.Count -gt 0) {
    try { Queue-Upload -Body $allJson -Items $items -Count $sorted.Count } catch { Write-Log ("Website upload problem: " + $_.Exception.Message) }
  }

  if ($written -gt 0) {
    Write-Log ("Synced {0} characters from {1} accounts; updated {2} account files." -f $sorted.Count, $accounts.Count, $written)
  }
  return $skipped
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$forever = Find-ForeverPath $WowPath
if ($PrintPath) {
  if ($forever) { Write-Output $forever }
  exit 0
}
if (-not $forever) {
  Write-Log 'Could not find the WoW Forever folder. Run again with -WowPath "C:\path\to\World of Warcraft\_forever_".'
  exit 1
}

if ($Once) {
  $null = Invoke-Sync $forever
  Write-Log 'Done.'
  exit 0
}

$mutex = New-Object System.Threading.Mutex($false, 'Local\AltLedgerSync')
$owned = $false
try {
  $owned = $mutex.WaitOne(0)
} catch {
  # An earlier sync was stopped while it held the lock (for example by the
  # installer). Windows hands the lock over with an error; it is ours now.
  # PowerShell wraps that error, so look inside it too.
  $ex = $_.Exception
  $abandoned = $false
  while ($ex) {
    if ($ex -is [System.Threading.AbandonedMutexException]) { $abandoned = $true }
    $ex = $ex.InnerException
  }
  if ($abandoned) { $owned = $true } else { throw }
}
if (-not $owned) {
  Write-Log 'AltLedger Sync is already running.'
  exit 0
}

Write-Log "AltLedger Sync started. Watching $forever\WTF\Account"
$lastSig = $null
$pendingSig = $null
while ($true) {
  try {
    $sig = Get-Signature (Get-AccountDirs $forever)
    if ($sig -ne $lastSig) {
      if ($sig -eq $pendingSig) {
        # Unchanged for one full check, so the game has finished saving.
        $res = Invoke-Sync $forever
        $skipped = [int](@($res)[-1])
        $lastSig = Get-Signature (Get-AccountDirs $forever)
        # A file the game was saving gets another try on the next check.
        if ($skipped -gt 0) { $lastSig = $null }
        $pendingSig = $null
      } else {
        $pendingSig = $sig
      }
    }
  } catch {
    Write-Log ("Sync problem, will retry: " + $_.Exception.Message)
    $pendingSig = $null
  }
  # A website upload that failed gets another try every minute.
  if ($script:PendingBody -and (Get-Date) -ge $script:NextUploadTry) {
    try { Send-Upload } catch { }
  }
  Start-Sleep -Seconds $PollSeconds
}
