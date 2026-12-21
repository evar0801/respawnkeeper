# ============================================================
# Invoke-CtrlCStopTest.ps1 - a Ctrl+C stop must not cost the supervisor its life.
# Runs on PowerShell 7 (pwsh).
#
# [R-112]. On the real Valheim server 11 of 37 stops ended with the supervisor vanishing:
# no "finished" line, STATUS.txt frozen, harness.lock left behind. Invoke-LiveTest
# L5 and L6 could not see it, because their fixture stops with a script and their
# supervisor writes to a pipe, so neither ever lost a console. This one has the
# real shape: stop.kind = ctrlc, and a supervisor started the way server_ctl starts
# it (WScript.Shell.Run from a parent that has already gone).
#
# Everything runs in a throwaway sandbox with a copy of ping.exe as the "game":
# it exits on Ctrl+C and leaves cmd.exe at "Terminate batch job (Y/N)?", as
# Valheim's launcher does.
#
#   pwsh -File tests\Invoke-CtrlCStopTest.ps1
#   pwsh -File tests\Invoke-CtrlCStopTest.ps1 -Laps 8
#   pwsh -File tests\Invoke-CtrlCStopTest.ps1 -HarnessDir <another checkout>\harness
# ============================================================

param(
  [string]$HarnessDir = '',
  [string]$Sandbox = '',
  [switch]$KeepSandbox,
  [int]$Laps = 4
)

$ErrorActionPreference = 'Continue'
if (-not $HarnessDir) { $HarnessDir = Split-Path -Parent $PSScriptRoot }
if (-not $Sandbox) { $Sandbox = Join-Path $env:TEMP ('rk-ctrlc-' + (Get-Date -Format 'yyyyMMdd_HHmmss')) }

$script:pass = 0; $script:fail = 0
function Group([string]$n) { Write-Host ''; Write-Host ('== ' + $n + ' ' + ('=' * [Math]::Max(0, 62 - $n.Length))) }
function Check([string]$w, [bool]$c, [string]$d) {
  if ($c) { $script:pass++; Write-Host ('  PASS  ' + $w) }
  else { $script:fail++; Write-Host ('  FAIL  ' + $w); if ($d) { Write-Host ('        ' + $d) } }
}

$Games = Join-Path $Sandbox 'games'
New-Item -ItemType Directory -Force -Path $Games | Out-Null
[System.IO.File]::WriteAllText((Join-Path $Games 'ctrlcgame.psd1'), @'
@{
  id          = 'ctrlcgame'
  displayName = 'Ctrl+C stop test fixture (NOT a real game)'
  verified     = @{ layout = $true; launch = $true; stop = $true }
  verifiedNote = 'Test fixture. Built by tests\Invoke-CtrlCStopTest.ps1 immediately before use.'
  detect = @{ allOf = @('rkctrlcgame.exe'); anyOf = @('start-game.bat') }
  launch  = @{ kind = 'script'; script = 'start-game.bat' }
  capture = @{ stdout = $false }
  stop = @{ kind = 'ctrlc'; timeoutSec = 60 }
  process = @{ names = @('rkctrlcgame'); matchCommandLine = $false }
  paths = @{ logDir = 'logs'; logFile = 'logs\game-*.log' }
  evidence = @{ cleanShutdown = 'never printed'; exception = 'never printed' }
  rules = ''
  logscan = ''
}
'@, (New-Object System.Text.UTF8Encoding($false)))

function New-Server([string]$Name) {
  $d = Join-Path $Sandbox $Name
  New-Item -ItemType Directory -Force -Path (Join-Path $d 'logs'), (Join-Path $d 'respawnkeeper') | Out-Null
  Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\PING.EXE') -Destination (Join-Path $d 'rkctrlcgame.exe') -Force
  $bat = "@echo off`r`nset HERE=%~dp0`r`n`"%HERE%rkctrlcgame.exe`" -n 900 127.0.0.1 > `"%HERE%logs\game-%RANDOM%.log`"`r`nexit /b 0`r`n"
  [System.IO.File]::WriteAllText((Join-Path $d 'start-game.bat'), $bat, (New-Object System.Text.ASCIIEncoding))
  $srvProfile = [ordered]@{
    schema = 'respawnkeeper/profile/2'; profile = 'custom'
    autoRestart = $true; autoRepair = $false; enableToast = $false; enableConsoleWindow = $false
    restartAfterUnknownExit = $true; restartBackoffSec = 1; soakMin = 0
    dailyMaintenance = [ordered]@{ enabled = $false; restartAfter = $false; analyzeLogs = $false; forcedWarnSeconds = 3 }
  }
  [System.IO.File]::WriteAllText((Join-Path $d 'respawnkeeper\profile.json'), ($srvProfile | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))
  return $d
}

function Start-Supervisor([string]$Dir) {
  # WScript.Shell.Run from a pwsh that exits at once: server_ctl's shape. The
  # parent being gone is what decides whether a console can ever be re-attached.
  $rk = Join-Path $HarnessDir 'respawnkeeper.ps1'
  $cmd = "pwsh -NoProfile -ExecutionPolicy Bypass -File `"$rk`" -ServerDir `"$Dir`" -GamesDir `"$Games`""
  $inner = "(New-Object -ComObject WScript.Shell).Run('" + ($cmd -replace "'", "''") + "', 7, `$false) | Out-Null"
  Start-Process -FilePath (Get-Command pwsh).Source -WindowStyle Hidden -ArgumentList @('-NoProfile', '-Command', $inner) | Out-Null
  $lock = Join-Path $Dir 'respawnkeeper\harness.lock'
  $deadline = (Get-Date).AddSeconds(30)
  while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 300
    if (Test-Path -LiteralPath $lock) {
      try {
        $p = [System.Diagnostics.Process]::GetProcessById([int]((Get-Content -LiteralPath $lock -Raw | ConvertFrom-Json).pid))
        [void]$p.Handle   # taken now, so ExitCode can still be read after it has gone
        return $p
      } catch {}
    }
  }
  return $null
}

function Get-GamePid { @(Get-Process -Name 'rkctrlcgame' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id }) }

function Wait-GamePid([int[]]$Not, [int]$Sec) {
  $deadline = (Get-Date).AddSeconds($Sec)
  while ((Get-Date) -lt $deadline) {
    $now = @(Get-GamePid | Where-Object { $Not -notcontains $_ })
    if ($now.Count -gt 0) { return $now[0] }
    Start-Sleep -Milliseconds 300
  }
  return 0
}

function Read-Wd([string]$Dir) {
  $f = Join-Path $Dir 'respawnkeeper\watchdog.log'
  if (Test-Path -LiteralPath $f) { return (Get-Content -LiteralPath $f -Raw) }
  return ''
}

function Test-Finished([string]$Dir, $Sup, [string]$What) {
  $exited = $Sup.WaitForExit(60000)
  $wd = Read-Wd $Dir
  $tail = (($wd -split "`r?`n" | Select-Object -Last 3) -join ' | ')
  Check ($What + ': the supervisor exited 0') ($exited -and ($Sup.ExitCode -eq 0)) ('exited=' + $exited + ' code=' + $(if ($exited) { $Sup.ExitCode } else { '-' }) + ' | ' + $tail)
  Check ($What + ': it wrote "finished"') ($wd -match 'respawnkeeper finished') $tail
  $status = Get-Content -LiteralPath (Join-Path $Dir 'respawnkeeper\STATUS.txt') -Raw -ErrorAction SilentlyContinue
  Check ($What + ': STATUS says STOPPED') ($status -match 'STATE: STOPPED') $status
  Check ($What + ': harness.lock is gone') (-not (Test-Path -LiteralPath (Join-Path $Dir 'respawnkeeper\harness.lock'))) ''
}

Write-Host ('  harness: ' + $HarnessDir)
Write-Host ('  sandbox: ' + $Sandbox)

# ---- a plain stop, several times: the failure was intermittent ---------------
Group ('C1. Ctrl+C stop, ' + $Laps + ' laps')
for ($i = 1; $i -le $Laps; $i++) {
  $d = New-Server ('stop' + $i)
  $sup = Start-Supervisor $d
  $game = Wait-GamePid @() 30
  Check ("lap $i : the game came up") ($null -ne $sup -and $game -gt 0) (Read-Wd $d)
  if ($sup -and $game) {
    Start-Sleep -Seconds 3
    New-Item -ItemType File -Path (Join-Path $d 'STOP_SERVER') -Force | Out-Null
    Test-Finished $d $sup ("lap $i")
    Check ("lap $i : the game is really gone") ((Get-GamePid).Count -eq 0) ''
  }
  Get-Process -Name 'rkctrlcgame' -ErrorAction SilentlyContinue | Stop-Process -Force
}

# ---- the supervisor has to go on working AFTER a Ctrl+C ----------------------
# A plain stop has little left to do once the signal is sent. A maintenance
# restart has the whole next run to get through, and a crash in that run is the
# job this program exists for.
Group 'C2. Ctrl+C -> restart -> crash -> restart -> Ctrl+C'
$d = New-Server 'chain'
$sup = Start-Supervisor $d
$first = Wait-GamePid @() 30
Check 'the game came up' ($null -ne $sup -and $first -gt 0) (Read-Wd $d)
if ($sup -and $first) {
  Start-Sleep -Seconds 3
  New-Item -ItemType File -Path (Join-Path $d 'MAINTENANCE_NOW') -Force | Out-Null
  $second = Wait-GamePid @($first) 90
  Check 'the maintenance Ctrl+C brought a NEW game up' ($second -gt 0) (Read-Wd $d)
  if ($second) {
    Start-Sleep -Seconds 3
    Stop-Process -Id $second -Force -ErrorAction SilentlyContinue
    $third = Wait-GamePid @($first, $second) 90
    Check 'a crash after that Ctrl+C was recovered from' ($third -gt 0) (Read-Wd $d)
    if ($third) {
      Start-Sleep -Seconds 3
      New-Item -ItemType File -Path (Join-Path $d 'STOP_SERVER') -Force | Out-Null
      Test-Finished $d $sup 'after the chain'
    }
  }
}
Get-Process -Name 'rkctrlcgame' -ErrorAction SilentlyContinue | Stop-Process -Force

# ---- summary ----------------------------------------------------------------
Write-Host ''
Write-Host ('=' * 66)
Write-Host ('  PASS ' + $script:pass + '   FAIL ' + $script:fail)
Write-Host ('=' * 66)
if ($KeepSandbox) { Write-Host ('  sandbox kept: ' + $Sandbox) }
else { Remove-Item -LiteralPath $Sandbox -Recurse -Force -ErrorAction SilentlyContinue }
if ($script:fail -gt 0) { exit 1 }
exit 0
