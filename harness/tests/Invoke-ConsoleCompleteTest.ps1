# ============================================================
# Invoke-ConsoleCompleteTest.ps1 - the console window's command completion
# ([R-NEW], ui\rk-complete.ps1), end to end against a REAL window.
#
#   pwsh -File harness\tests\Invoke-ConsoleCompleteTest.ps1
#
# Two parts:
#   1. the grammar (Get-RkCompletions) against the shipped Valheim and
#      Minecraft templates - no window, about a second
#   2. a real console window (rk-console.ps1 -DriveKeys) opened on a
#      throwaway Valheim-shaped folder in %TEMP%: keys go through the box's own
#      handlers, and what the window shows is read back from its controls
#
# NO SERVER IS INVOLVED. The folder holds a fake log with two [RKB1] joins and a
# server.pid naming this test's own process, which is all the window needs to
# think a supervisor is listening. Enter really writes into that folder's
# console-in\, which is how the test sees what would have been sent.
# Exit 0 = all passed.
# ============================================================
param([switch]$Keep)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$harness = Split-Path -Parent $here
$fail = 0
function Check([string]$name, [bool]$ok, [string]$detail = '') {
  if ($ok) { Write-Host ('PASS ' + $name) }
  else { Write-Host ('FAIL ' + $name + $(if ($detail) { '  -> ' + $detail } else { '' })); $script:fail++ }
}

# ---- 1. the grammar ---------------------------------------------------------
Add-Type -AssemblyName PresentationFramework
. (Join-Path $harness 'ui\rk-complete.ps1')
$vh = Get-RkCommandSpec -Template (Import-PowerShellDataFile (Join-Path $harness 'games\valheim.psd1'))
$mc = Get-RkCommandSpec -Template (Import-PowerShellDataFile (Join-Path $harness 'games\minecraft.psd1'))
$pw = Get-RkCommandSpec -Template (Import-PowerShellDataFile (Join-Path $harness 'games\palworld.psd1'))
function Ins($spec, [string]$text, [string[]]$players = @('Alex', 'Rolf'), [string[]]$hist = @()) {
  @((Get-RkCompletions -Text $text -Spec $spec -Players $players -History $hist).Items | ForEach-Object { $_.Insert })
}
Check 'verb prefix'              ((Ins $vh 'setsk') -contains 'setskill ')
Check 'verb without args has no trailing space' ((Ins $vh 'playe') -contains 'players')
Check 'exact verb offers nothing' ((Ins $vh 'players').Count -eq 0)
Check 'skill values'             (((Ins $vh 'setskill kni') -join '|') -eq 'setskill Knives ')
Check 'skill read from the game includes Dodge' ((Ins $vh 'setskill dod') -contains 'setskill Dodge ')
Check 'level values'             ((Ins $vh 'setskill Knives ') -contains 'setskill Knives 50 ')
Check 'player is the roster'     (((Ins $vh 'setskill Knives 50 ') -join '|') -eq 'setskill Knives 50 Alex|setskill Knives 50 Rolf')
Check 'last argument has no trailing space' ((Ins $vh 'kick r') -contains 'kick Rolf')
Check 'optional [player] is a value' ((Ins $vh 'raid ') -contains 'raid Alex')
Check 'contains-match after prefix' ((Ins $vh 'event troll') -contains 'event foresttrolls ')
Check 'free text offers nothing'  ((Ins $vh 'say he').Count -eq 0)
Check 'history predicts'          ((Ins $vh 'say he' -hist @('say hello world')) -contains 'say hello world')
Check 'hint is the usage line'    ((Get-RkCompletions -Text 'setskill ' -Spec $vh).Hint -eq 'setskill <skill> <level> <player>')
Check 'minecraft literal subcommand' ((Ins $mc 'time s') -contains 'time set ')
Check 'minecraft choice'          ((Ins $mc 'time set n') -contains 'time set night')
Check 'minecraft branch by literal' ((Ins $mc 'whitelist add ' -players @('Steve')) -contains 'whitelist add Steve')
Check 'no commands block completes nothing' (@($pw.Usages).Count -eq 0)

# ---- 2. a real window --------------------------------------------------------
$dir = Join-Path ([System.IO.Path]::GetTempPath()) ('rk-complete-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Force -Path (Join-Path $dir 'logs'), (Join-Path $dir 'savedir'), (Join-Path $dir 'respawnkeeper') | Out-Null
Set-Content -LiteralPath (Join-Path $dir 'start_everheim_server.bat') -Value '@echo off' -Encoding ascii
# The parentheses around the first line are load-bearing: ',' binds tighter
# than '+', and without them all three lines became one string.
$log = @(
  ('11/22/2026 10:00:00: [RKB1] up v=1.1.0 inbox=' + (Join-Path $dir 'respawnkeeper\console-in')),
  '11/22/2026 10:01:00: [RKB1] join name=Alex uid=1',
  '11/22/2026 10:02:00: [RKB1] join name=Rolf uid=2'
)
Set-Content -LiteralPath (Join-Path $dir 'logs\everheim_20261122_100000.log') -Value $log -Encoding utf8
Set-Content -LiteralPath (Join-Path $dir 'respawnkeeper\server.pid') -Value $PID -Encoding ascii

$steps = @(
  'type:setsk',            # list: setskill
  'key:Tab',               # -> "setskill " and the skills appear
  'type:kni',              # -> Knives only
  'key:Tab',               # -> "setskill Knives "
  'key:Down', 'key:Down', 'key:Down',
  'key:Return',            # arrows moved the selection: Enter takes "50"
  'key:Tab',               # first player
  'key:Return',            # nothing selected by arrow: Enter SENDS
  'type:ev',
  'key:Ctrl+Space',
  'key:Escape',
  'key:Up',                # history: the line just sent
  'box:tablet',
  'type:kick r',
  'key:Tab'
)
$out = & pwsh -NoProfile -STA -File (Join-Path $harness 'ui\rk-console.ps1') -ServerDir $dir -DriveKeys ($steps -join '||') 2>&1 | ForEach-Object { [string]$_ }
$drive = @($out | Where-Object { $_ -like '`[drive`]*' })
$drive | ForEach-Object { Write-Host ('  ' + $_) }
function Row([string]$step) { @($drive | Where-Object { $_ -like ('`[drive`] ' + $step + ' *') }) }
function RowAt([int]$i) { $drive[$i + 1] }   # row 0 is the spec line

Check 'window: roster names reached the box' ($drive[0] -match 'players=Alex,Rolf' -and $drive[0] -match 'boxEnabled=True') $drive[0]
Check 'window: typing opens the list'         ((RowAt 0) -match 'popup=open h=[1-9]' -and (RowAt 0) -match 'items=setskill <skill> <level> <player>') (RowAt 0)
Check 'window: Tab fills the verb'             ((RowAt 1) -match 'text=\[setskill \]' -and (RowAt 1) -match 'items=Swords ; Knives') (RowAt 1)
Check 'window: hint shows the usage'           ((RowAt 1) -match 'hint=\[setskill <skill> <level> <player>\]') (RowAt 1)
Check 'window: narrowing'                      ((RowAt 2) -match 'items=Knives$') (RowAt 2)
Check 'window: Tab fills the skill'            ((RowAt 3) -match 'text=\[setskill Knives \]') (RowAt 3)
Check 'window: arrows move the selection'      ((RowAt 6) -match 'sel=3') (RowAt 6)
Check 'window: Enter after arrows accepts'     ((RowAt 7) -match 'text=\[setskill Knives 50 \]' -and (RowAt 7) -match 'items=Alex ; Rolf') (RowAt 7)
Check 'window: Tab fills the player'           ((RowAt 8) -match 'text=\[setskill Knives 50 Alex\]') (RowAt 8)
Check 'window: plain Enter sends as typed'     ((RowAt 9) -match 'text=\[\]') (RowAt 9)
Check 'window: Ctrl+Space lists'               ((RowAt 11) -match 'items=event <event> \[player\]') (RowAt 11)
Check 'window: Esc closes'                     ((RowAt 12) -match 'popup=closed') (RowAt 12)
Check 'window: Up recalls the sent line'       ((RowAt 13) -match 'text=\[setskill Knives 50 Alex\]' -and (RowAt 13) -match 'popup=closed') (RowAt 13)
Check 'window: tablet box completes too'       ((RowAt 16) -match 'text=\[kick Rolf\]') (RowAt 16)
$q = @($drive | Where-Object { $_ -like '*queued*' })
Check 'window: the sent line is what was in the box' ($q.Count -eq 1 -and $q[0] -match '= \[setskill Knives 50 Alex\]$') ($q -join ' / ')
if (-not ($out -match 'drive')) { $out | Select-Object -Last 30 | ForEach-Object { Write-Host ('  ! ' + $_) } }

if (-not $Keep) { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ''
if ($fail -eq 0) { Write-Host 'ALL PASS'; exit 0 } else { Write-Host ($fail.ToString() + ' FAILED'); exit 1 }
