# ============================================================
# rk-autostart.ps1 - start ONE server under respawnkeeper when the operator logs on ([R-117]).
# Runs on PowerShell 7 (pwsh).
#
# A standing server is only standing until the next Windows Update restart. This
# registers a logon task that runs the supervisor on one server folder.
#
#   pwsh -File rk-autostart.ps1 -ServerDir <dir>            what it would do; changes nothing
#   pwsh -File rk-autostart.ps1 -ServerDir <dir> -Install   register it
#   pwsh -File rk-autostart.ps1 -ServerDir <dir> -Remove    take it away
#
# ONE TASK PER GAME, not per folder: 7dtd's vanilla and modded share a port, so a
# second -Install replaces the first rather than racing it at the next logon.
#
# -Install REFUSES A GAME WHOSE STOP HAS NOT BEEN VERIFIED. This starts a server
# friends connect to with nobody at the keyboard, and verified.stop is the same
# gate that holds automatic restarts back.
#
# conhost --headless, because with Windows Terminal as the default terminal
# -WindowStyle Hidden alone still opens a window at logon
# (the project notes).
#
# Task Scheduler is the only thing this writes. The server folder is not touched.
# ============================================================

param(
  [Parameter(Mandatory)][string]$ServerDir,
  [switch]$Install,
  [switch]$Remove,
  [string]$GamesDir = ''
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\rk-common.ps1')

$ServerDir = Resolve-RkServerDir -Path $ServerDir -GamesDir $GamesDir
$game = Find-RkGame -ServerDir $ServerDir -Templates (Get-RkGameTemplates -GamesDir $GamesDir)
if (-not $game) { Write-Host 'No game template recognises this folder.'; exit 2 }

$supervisor = Join-Path $PSScriptRoot 'respawnkeeper.ps1'
$taskName = 'respawnkeeper-autostart-' + $game.id
$pwshExe = (Get-Command pwsh).Source
$taskArgs = ('--headless "' + $pwshExe + '" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $supervisor + '" -ServerDir "' + $ServerDir + '"')
if ($GamesDir) { $taskArgs += (' -GamesDir "' + $GamesDir + '"') }

$existing = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
$blocked = @()
if (-not (Get-RkGameVerificationLevel -Template $game).stop) { $blocked += ('verified.stop is false for ' + $game.id + '. Stop the real server once under the supervisor first.') }
if (-not (Test-Path -LiteralPath (Join-Path (Get-RkStateDir -ServerDir $ServerDir) 'profile.json'))) { $blocked += 'this folder has no profile.json. Run rk-setup.ps1 on it first.' }

Write-Host ('task       = ' + $taskName + $(if ($existing) { '  (registered, ' + $existing.State + ')' } else { '  (not registered)' }))
Write-Host ('runs       = conhost.exe ' + $taskArgs)
Write-Host 'when       = at logon of this user, one minute later'
foreach ($b in $blocked) { Write-Host ('blocked    = ' + $b) }

if ($Remove) {
  if ($existing) { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false; Write-Host 'removed.' }
  else { Write-Host 'nothing to remove.' }
  exit 0
}
if (-not $Install) { exit 0 }
if ($blocked.Count -gt 0) { Write-Host 'Not registered.'; exit 3 }

$action = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument $taskArgs -WorkingDirectory $PSScriptRoot
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$trigger.Delay = 'PT1M'
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
Write-Host 'registered.'
exit 0
