# ============================================================
# rk-backup.ps1 - keep a copy of the world before starting over it ([R-117]).
#
# A restart after a crash is the moment a damaged world turns into the only world:
# the first autosave writes over whatever was still good. So the supervisor copies
# the save BEFORE it starts the game again, and again inside the maintenance window
# when that is on.
#
# THE TEMPLATE OPTS IN. A game with no backup block is not touched:
#   backup = @{
#     dirs      = @('..\..\data\{leaf}\Saves')            # every run
#     onceDirs  = @('..\..\data\{leaf}\GeneratedWorlds')  # the first run only
#     keep      = 7                                       # generations
#     minFreeGB = 10                                      # below this, do not copy
#   }
#
# TWO RULES, the same two Invoke-RkMaintenanceHook has:
#   1. This can NEVER keep the server down. Every failure ends in a returned
#      object, never a throw and never a value the caller could read as "stop".
#   2. Only a stopped server is copied. A file copied while the game writes it
#      survives as a backup that is broken in a way nobody finds until it is needed.
#
# A run that fails leaves a .partial_ folder, never something that counts as a
# generation. Nothing here restores: rolling a world back erases what people did
# in it, which is a person's decision.
# ============================================================

function Get-RkBackupPlan {
  # What a backup of this server would do. Reads nothing but the template.
  param([Parameter(Mandatory)][string]$ServerDir, [Parameter(Mandatory)]$Template)
  $b = $Template.backup
  if (-not $b) { return @{ enabled = $false } }
  $resolve = {
    param($rel)
    $p = [System.IO.Path]::GetFullPath((Join-Path $ServerDir ([string]$rel)))
    return @{ name = (Split-Path -Leaf $p); path = $p }
  }
  $keep = 7
  if ($b.keep) { $keep = [Math]::Max(1, [int]$b.keep) }
  $minFree = 10
  if ($null -ne $b.minFreeGB) { $minFree = [double]$b.minFreeGB }
  return @{
    enabled   = $true
    dirs      = @(@($b.dirs) | Where-Object { $_ } | ForEach-Object { & $resolve $_ })
    onceDirs  = @(@($b.onceDirs) | Where-Object { $_ } | ForEach-Object { & $resolve $_ })
    keep      = $keep
    minFreeGB = $minFree
    dest      = (Join-Path (Get-RkStateDir -ServerDir $ServerDir) 'backup')
  }
}

function Get-RkFolderBytes {
  param([Parameter(Mandatory)][string]$Path)
  $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
  if ($sum) { return [double]$sum }
  return [double]0
}

function Get-RkFreeBytes {
  param([Parameter(Mandatory)][string]$Path)
  return [double]([System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Path)))).AvailableFreeSpace
}

function Invoke-RkBackup {
  # Returns @{ done; skipped; reason; path; sizeMB; seconds; pruned }.
  # done=false with skipped=true is a decision; with skipped=false, a failure.
  param(
    [Parameter(Mandatory)][string]$ServerDir,
    [Parameter(Mandatory)]$Template,
    [Parameter(Mandatory)][string]$Why,
    $Loader = $null,
    [scriptblock]$FreeBytes = { param($p) Get-RkFreeBytes -Path $p }
  )
  $r = @{ done = $false; skipped = $true; reason = ''; path = ''; sizeMB = 0; seconds = 0; pruned = 0 }
  $partial = ''
  try {
    $plan = Get-RkBackupPlan -ServerDir $ServerDir -Template $Template
    if (-not $plan.enabled) { $r.reason = 'this game declares no backup'; return $r }

    $live = Get-RkServerLiveness -ServerDir $ServerDir -Loader $Loader -Template $Template
    if ($live.alive) { $r.reason = ('the server reads alive (' + (@($live.reasons) -join '; ') + ')'); return $r }

    $sources = @($plan.dirs | Where-Object { Test-Path -LiteralPath $_.path })
    if ($sources.Count -eq 0) { $r.reason = 'nothing to copy yet'; return $r }

    $once = @($plan.onceDirs | Where-Object {
      (Test-Path -LiteralPath $_.path) -and (-not (Test-Path -LiteralPath (Join-Path $plan.dest ('_once\' + $_.name))))
    })
    $bytes = [double]0
    foreach ($s in @($sources + $once)) { $bytes += Get-RkFolderBytes -Path $s.path }
    New-Item -ItemType Directory -Force -Path $plan.dest | Out-Null
    $free = [double](& $FreeBytes $plan.dest)
    if (($free - $bytes) -lt ($plan.minFreeGB * 1GB)) {
      $r.reason = ('only ' + [Math]::Round($free / 1GB, 1) + ' GB free and this needs ' + [Math]::Round($bytes / 1GB, 2) + ' GB; the floor is ' + $plan.minFreeGB + ' GB')
      return $r
    }

    $r.skipped = $false
    $t0 = Get-Date
    Get-ChildItem -LiteralPath $plan.dest -Directory -Filter '.partial_*' -Force -ErrorAction SilentlyContinue |
      Remove-Item -Recurse -Force -ErrorAction SilentlyContinue

    $name = ((Get-RkStamp) + '_' + ($Why -replace '[^A-Za-z0-9-]', ''))
    $partial = Join-Path $plan.dest ('.partial_' + $name)
    New-Item -ItemType Directory -Force -Path $partial | Out-Null
    foreach ($s in $sources) {
      Copy-Item -LiteralPath $s.path -Destination (Join-Path $partial $s.name) -Recurse -Force -ErrorAction Stop
    }
    $final = Join-Path $plan.dest $name
    Move-Item -LiteralPath $partial -Destination $final -ErrorAction Stop
    $partial = ''

    foreach ($s in $once) {
      $to = Join-Path $plan.dest ('_once\' + $s.name)
      New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
      $tmp = $to + '.partial'
      Copy-Item -LiteralPath $s.path -Destination $tmp -Recurse -Force -ErrorAction Stop
      Move-Item -LiteralPath $tmp -Destination $to -ErrorAction Stop
    }

    $generations = @(Get-ChildItem -LiteralPath $plan.dest -Directory -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -match '^\d{8}_\d{6}_' } | Sort-Object Name)
    foreach ($old in @($generations | Select-Object -First ([Math]::Max(0, $generations.Count - $plan.keep)))) {
      Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction Stop
      $r.pruned++
    }

    $r.done    = $true
    $r.path    = $final
    $r.sizeMB  = [Math]::Round($bytes / 1MB, 1)
    $r.seconds = [Math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    $r.reason  = 'copied'
  } catch {
    $r.done = $false
    $r.skipped = $false
    $r.reason = $_.Exception.Message
    if ($partial) { Remove-Item -LiteralPath $partial -Recurse -Force -ErrorAction SilentlyContinue }
  }
  return $r
}
