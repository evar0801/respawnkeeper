# ============================================================
# rk-jev.ps1 - optional Jev hint for crashes Tier1 could not match
# Runs on PowerShell 7 (pwsh). Dot-sourced by rk-diagnose.ps1.
#
# Jev (TypeSafe, https://docs.typesafe.ai) is a "System One" model: it does not
# write text, it picks one option from a list and says how sure it is. That is
# exactly the shape of "which of our known crash causes does this look like?",
# so when no Tier1 pattern matched we can ask it - for a few hundredths of a
# cent - and hand the guess to the human and to the Tier2/Tier3 escalation.
#
# What this is NOT ([R-006]): it is not a verdict. The answer is written to
# diagnosis.json as `jevHint` and the action stays ESCALATE. rk-repair.ps1 never
# reads it. A wrong guess costs a misleading line in a report; a wrong guess
# that moved a jar would cost a server.
#
# OFF BY DEFAULT. It turns on only when BOTH hold:
#   - profile.json has "jevHint": true, or the environment has RK_JEV=1
#   - TYPESAFE_API_KEY is set (the key is created by the owner, never by us)
# It sends only an excerpt of the crash report, cut before the system details
# and with IPs, UUIDs, Steam IDs, Windows user names and player names masked.
# It never throws: every failure comes back as a status string.
# ============================================================

# The questions and thresholds live here, in one place, so a person can review
# them without reading the plumbing (docs.typesafe.ai/agent-skill.md).
$script:RkJev = @{
  BaseUrl       = 'https://api.typesafe.ai'
  Model         = 'jev-latest'   # pin a version (e.g. jev-1.14.0) once MinConfidence is tuned against it
  MinConfidence = 0.6            # below this the hint is reported as 'unsure'
  MaxChars      = 12000          # excerpt limit; the API allows 32k tokens per question
  MaxAttempts   = 3              # 429 / 529 only (docs.typesafe.ai/api/errors.md)
  TimeoutSec    = 20
  PricePerToken = 0.042 / 1000000  # docs.typesafe.ai/models.md, 2026-10-26: input only, output free
  NoneKey       = 'none'
  Instructions  = 'Which listed cause best explains why the game server crashed, according to the crash report in `state`? Choose none when no listed cause clearly applies.'
}

function Test-RkJevWanted {
  param([Parameter(Mandatory)][string]$ServerDir)
  if ($env:RK_JEV -eq '1') { return $true }
  try {
    $prof = Get-RkProfile -ServerDir $ServerDir
    if ($prof -and ($null -ne $prof.PSObject.Properties['jevHint'])) { return [bool]$prof.jevHint }
  } catch {}
  return $false
}

function Protect-RkJevText {
  # Mask what identifies a person before anything leaves the PC. The same idea
  # as CyberRange's mask_line, widened to the shapes Minecraft reports carry.
  param([string]$Text)
  if (-not $Text) { return '' }
  $t = $Text
  $t = [regex]::Replace($t, '(?<!\d)(?:\d{1,3}\.){3}\d{1,3}(?!\d)', '<IP>')
  $t = [regex]::Replace($t, '(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b', '<UUID>')
  $t = [regex]::Replace($t, '(?<!\d)\d{17}(?!\d)', '<ID17>')
  $t = [regex]::Replace($t, '(?i)([\\/]Users[\\/])[^\\/\s"'']+', '$1<USER>')
  $t = [regex]::Replace($t, "(ServerPlayer|EntityPlayerMP|ServerPlayerEntity)\['[^']*'", "`$1['<PLAYER>'")
  $t = [regex]::Replace($t, '(?m)^(\s*(?:Entity Name|Player Name|Name)\s*:\s*).+$', '$1<PLAYER>')
  $t = [regex]::Replace($t, '\b[A-Za-z0-9_]{3,16}(?= (?:joined|left) the game)', '<PLAYER>')
  return $t
}

function Get-RkJevExcerpt {
  # The part of a report that says what broke. "-- System Details --" onwards is
  # the mod list and the JVM flags: hundreds of lines that are unrelated to the
  # decision, which is the jaggedness Jev documents as costing accuracy
  # (docs.typesafe.ai/model-jaggedness/jev-1.13.md, "Large state").
  param([string]$ReportText, [int]$MaxChars = $script:RkJev.MaxChars)
  if (-not $ReportText) { return '' }
  $cut = $ReportText.IndexOf('-- System Details --')
  $t = if ($cut -gt 0) { $ReportText.Substring(0, $cut) } else { $ReportText }
  if ($t.Length -gt $MaxChars) { $t = $t.Substring(0, $MaxChars) }
  return (Protect-RkJevText -Text $t)
}

function New-RkJevRequest {
  # Two copies of the same Choice, options in opposite order: Jev 1.13 can lean
  # towards the first option, and asking both ways costs one state, not two
  # (the state is ingested once per request).
  param([Parameter(Mandatory)][string]$Excerpt, [Parameter(Mandatory)][object[]]$Rules, [string]$Model = $script:RkJev.Model)
  $forward = [ordered]@{}
  foreach ($r in $Rules) {
    $desc = [string]$r.title
    if ($r.note) { $n = [string]$r.note; if ($n.Length -gt 240) { $n = $n.Substring(0, 240) }; $desc += '. ' + $n }
    $forward[[string]$r.id] = $desc
  }
  $forward[$script:RkJev.NoneKey] = 'None of the listed causes clearly fits this crash.'
  $backward = [ordered]@{}
  foreach ($k in @($forward.Keys)[($forward.Count - 1)..0]) { $backward[$k] = $forward[$k] }
  return [ordered]@{
    model     = $Model
    state     = $Excerpt
    questions = [ordered]@{
      cause          = [ordered]@{ type = 'choice'; instructions = $script:RkJev.Instructions; criteria = $forward }
      cause_reversed = [ordered]@{ type = 'choice'; instructions = $script:RkJev.Instructions; criteria = $backward }
    }
  }
}

function Invoke-RkJevHttp {
  param([Parameter(Mandatory)]$Request)
  $base = $script:RkJev.BaseUrl
  if ($env:TYPESAFE_BASE_URL) { $base = $env:TYPESAFE_BASE_URL.TrimEnd('/') }
  $u = [uri]$base
  if (($u.Scheme -ne 'https') -and ($u.Host -notin @('127.0.0.1', 'localhost', '::1'))) {
    throw "TYPESAFE_BASE_URL must be https (or a local address): $base"
  }
  $body = $Request | ConvertTo-Json -Depth 10 -Compress
  $headers = @{ Authorization = 'Bearer ' + $env:TYPESAFE_API_KEY }
  for ($i = 1; $i -le $script:RkJev.MaxAttempts; $i++) {
    try {
      return Invoke-RestMethod -Method Post -Uri ($base + '/v1/systemone') -Headers $headers -Body $body `
        -ContentType 'application/json; charset=utf-8' -TimeoutSec $script:RkJev.TimeoutSec
    } catch {
      $code = 0
      try { $code = [int]$_.Exception.Response.StatusCode } catch {}
      if (($code -notin @(429, 529)) -or ($i -eq $script:RkJev.MaxAttempts)) { throw }
      $wait = [Math]::Min([Math]::Pow(2, $i), 30)
      try { $ra = $_.Exception.Response.Headers.RetryAfter.Delta; if ($ra) { $wait = [Math]::Min($ra.TotalSeconds, 60) } } catch {}
      Start-Sleep -Seconds $wait
    }
  }
}

function Get-RkJevHint {
  # -> ordered hashtable that goes into diagnosis.json as `jevHint`.
  # status: off | no-key | no-rules | no-report | error | suggested | unsure | none
  param(
    [Parameter(Mandatory)][string]$ServerDir,
    [string]$ReportText,
    [object[]]$Rules,
    [scriptblock]$Invoker = { param($req) Invoke-RkJevHttp -Request $req }
  )
  $hint = [ordered]@{ asked = $false; status = 'off'; ruleId = ''; title = ''; confidence = $null
                      agreed = $null; model = ''; inputTokens = 0; costUsd = 0; note = '' }
  if (-not (Test-RkJevWanted -ServerDir $ServerDir)) { return $hint }
  if (-not $env:TYPESAFE_API_KEY) { $hint.status = 'no-key'; return $hint }
  if (-not $Rules -or $Rules.Count -eq 0) { $hint.status = 'no-rules'; return $hint }
  $excerpt = Get-RkJevExcerpt -ReportText $ReportText
  if (-not $excerpt.Trim()) { $hint.status = 'no-report'; return $hint }
  try {
    $req = New-RkJevRequest -Excerpt $excerpt -Rules $Rules
    $hint.asked = $true
    $resp = & $Invoker $req
    $a = $resp.answers.cause
    $b = $resp.answers.cause_reversed
    $hint.model = [string]$resp.model
    $hint.inputTokens = [int]$resp.usage.input_tokens
    $hint.costUsd = [Math]::Round($hint.inputTokens * $script:RkJev.PricePerToken, 8)
    $hint.agreed = ([string]$a.choice -eq [string]$b.choice)
    $hint.confidence = [Math]::Round([Math]::Min([double]$a.confidence, [double]$b.confidence), 3)
    if ([string]$a.choice -eq $script:RkJev.NoneKey -and $hint.agreed) {
      $hint.status = 'none'
      $hint.note = 'Jev also thinks none of the known causes fits.'
    } elseif ($hint.agreed -and $hint.confidence -ge $script:RkJev.MinConfidence) {
      $hint.status = 'suggested'
      $hint.ruleId = [string]$a.choice
      $hint.title = [string](@($Rules | Where-Object { $_.id -eq $a.choice } | Select-Object -First 1).title)
      $hint.note = 'A guess from another model, not a Tier1 match. Check the evidence before acting on it.'
    } else {
      $hint.status = 'unsure'
      $hint.ruleId = [string]$a.choice
      $hint.note = $(if ($hint.agreed) { 'confidence below ' + $script:RkJev.MinConfidence } else { 'the answer changed when the options were reordered (' + $a.choice + ' / ' + $b.choice + ')' })
    }
  } catch {
    $hint.status = 'error'
    $hint.note = ([string]$_.Exception.Message) -replace '\s+', ' '
  }
  return $hint
}
