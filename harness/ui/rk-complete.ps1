# ============================================================
# rk-complete.ps1 - command completion for the console window's input boxes.
# Runs on PowerShell 7 (pwsh). Dot-sourced by rk-console.ps1.
#
# WHAT THE OPERATOR GETS ([R-NEW], 2026-11-22). Debugging stalled because
# nothing told them what the window would accept. Type the start of a command and
# a list appears above the box; Tab (or arrows + Enter, or a click) puts the
# chosen one into the box, and the list moves on to the next argument - player
# names for a player, the game's skill names for a skill.
#
# THE KEYS ARE PSReadLine'S, so a hand that knows a PowerShell prompt already
# knows this box (Get-PSReadLineKeyHandler, measured 2026-11-22):
#   Tab           complete with the selected candidate (TabCompleteNext)
#   Shift+Tab     move the selection back (TabCompletePrevious)
#   Ctrl+Space    show every candidate for this position (MenuComplete)
#   Up / Down     with the list open: move the selection
#                 with it closed:    previous / next sent line (PreviousHistory)
#   Enter         sends the line AS TYPED - unless the selection was moved with
#                 the arrows, in which case it takes that candidate first
#   Esc           closes the list
#
# ENTER DOES NOT AUTO-COMPLETE. The box sends what the operator typed and
# nothing else (the command queue's rule: a console that edits commands behind
# your back is worse than one that refuses them). Only a choice the operator
# made with a key - Tab, an arrow, a click - changes the text.
#
# THE WINDOW KNOWS NO GAME. What a game accepts is data in its template
# (games\<id>.psd1):
#
#   commands = @{
#     usage  = @('kick <player>', 'event <event> [player]', 'time set <day|night>', 'say <text...>')
#     values = @{ event = @('army_eikthyr', ...) }
#   }
#
#   word         a literal word; offered as itself
#   <a|b|c>      one of these words
#   <name>       a value from values.name; <player> is the live roster
#   <name...>    free text to the end of the line; nothing is offered
#   [ ... ]      the same, optional
#   anything else in <> with no values is free text: shown in the hint, no list
#
# A template with no usage still completes its verbs: the first word of each
# commands.examples entry. A template with neither completes nothing.
# ============================================================

function ConvertTo-RkUsageTokens {
  # 'setskill <skill> <level> <player>' -> one object per word.
  param([string]$Usage)
  $out = @()
  foreach ($w in @($Usage -split '\s+' | Where-Object { $_ })) {
    $opt = $false
    $body = $w
    # [player] and [<player>] mean the same: an optional word is almost always
    # a value, and writing the brackets twice is noise.
    if ($w -match '^\[(.+)\]$') {
      $opt = $true; $body = $Matches[1]
      if ($body -notmatch '^<.+>$') { $body = '<' + $body + '>' }
    }
    if ($body -match '^<(.+)>$') {
      $inner = $Matches[1]
      if ($inner.EndsWith('...')) {
        $out += [pscustomobject]@{ Kind = 'rest'; Text = $w; Name = $inner.TrimEnd('.'); Choices = @(); Optional = $opt }
      } elseif ($inner.Contains('|')) {
        $out += [pscustomobject]@{ Kind = 'choice'; Text = $w; Name = ''; Choices = @($inner -split '\|' | Where-Object { $_ }); Optional = $opt }
      } else {
        $out += [pscustomobject]@{ Kind = 'value'; Text = $w; Name = $inner; Choices = @(); Optional = $opt }
      }
    } else {
      $out += [pscustomobject]@{ Kind = 'literal'; Text = $body; Name = ''; Choices = @($body); Optional = $opt }
    }
  }
  return , $out
}

function Get-RkCommandSpec {
  # What the box can complete, from a game template. Never throws. A template
  # that says nothing about commands completes nothing: offering Minecraft's
  # verbs on Palworld (what the tablet's old fallback list did) would be a list
  # of commands that server does not have.
  param($Template, [string[]]$Fallback = @())
  $usage  = @()
  $values = @{}
  $cmds = $null
  try { $cmds = $Template.commands } catch { $cmds = $null }
  try { if ($cmds -and $cmds.usage) { $usage = @($cmds.usage | ForEach-Object { [string]$_ } | Where-Object { $_.Trim() }) } } catch { }
  try {
    if ($cmds -and $cmds.values) {
      foreach ($k in @($cmds.values.Keys)) { $values[[string]$k] = @($cmds.values[$k] | ForEach-Object { [string]$_ }) }
    }
  } catch { }
  if ($usage.Count -eq 0) {
    # Verbs only. An example's later words ('say hello', 'ban <name|id>') are
    # samples, not grammar - turning 'hello' into a literal would offer it as if
    # say only took that one word.
    $ex = $Fallback
    try { if ($cmds -and $cmds.examples) { $ex = @($cmds.examples) } } catch { }
    $seen = @{}
    foreach ($e in $ex) {
      $v = (([string]$e).Trim() -split '\s+')[0]
      if ($v -and -not $seen.ContainsKey($v.ToLowerInvariant())) { $seen[$v.ToLowerInvariant()] = $true; $usage += $v }
    }
  }
  $parsed = @()
  foreach ($u in $usage) {
    $tk = ConvertTo-RkUsageTokens -Usage $u
    if (@($tk).Count -gt 0 -and $tk[0].Kind -eq 'literal') { $parsed += [pscustomobject]@{ Usage = $u; Tokens = $tk } }
  }
  return [pscustomobject]@{ Usages = $parsed; Values = $values }
}

function Select-RkMatching {
  # Prefix matches first (in the order given), then the ones that merely
  # contain what was typed - "knife" still finds Knives, "troll" finds
  # foresttrolls. Case does not matter; duplicates are dropped.
  param([string[]]$Pool, [string]$Typed)
  $pre = New-Object System.Collections.Generic.List[string]
  $mid = New-Object System.Collections.Generic.List[string]
  $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
  foreach ($p in $Pool) {
    if (-not $p) { continue }
    if (-not $seen.Add($p)) { continue }
    if (-not $Typed) { $pre.Add($p); continue }
    if ($p.StartsWith($Typed, [System.StringComparison]::OrdinalIgnoreCase)) { $pre.Add($p) }
    elseif ($p.IndexOf($Typed, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $mid.Add($p) }
  }
  return @($pre) + @($mid)
}

function Get-RkCompletions {
  # The pure part: text in, candidates out. Completes the LAST word only (the
  # caret is assumed to be at the end; the box only asks when it is).
  #
  # Returns Items (Display, Insert, Kind = verb|arg|history) and Hint (the usage
  # line of the command being typed, '' while the verb itself is being typed).
  # Insert is the whole new text of the box, so accepting is one assignment.
  param(
    [string]$Text,
    [Parameter(Mandatory)]$Spec,
    [string[]]$Players = @(),
    [string[]]$History = @(),     # oldest first, as sent
    [switch]$All,                 # Ctrl+Space: offer even with nothing typed
    [int]$Max = 12
  )
  $items = New-Object System.Collections.ArrayList
  $hint = ''
  if ($null -eq $Text) { $Text = '' }
  $t = $Text.TrimStart()
  if (-not $t -and -not $All) { return [pscustomobject]@{ Items = @(); Hint = '' } }

  $cut  = $t.LastIndexOf(' ')
  $cur  = $(if ($cut -ge 0) { $t.Substring($cut + 1) } else { $t })
  $base = $(if ($cut -ge 0) { $t.Substring(0, $cut + 1) } else { '' })
  $done = @($base -split '\s+' | Where-Object { $_ })

  if ($done.Count -eq 0) {
    # Typing the verb. One row per verb, labelled with its first usage so the
    # arguments are visible before they are needed.
    $verbs = @($Spec.Usages | ForEach-Object { $_.Tokens[0].Text })
    foreach ($v in (Select-RkMatching -Pool $verbs -Typed $cur)) {
      $us = @($Spec.Usages | Where-Object { $_.Tokens[0].Text -ieq $v })
      $more = @($us | Where-Object { @($_.Tokens).Count -gt 1 }).Count -gt 0
      $ins = $v + $(if ($more) { ' ' } else { '' })
      if ($ins -ceq $Text) { continue }
      [void]$items.Add([pscustomobject]@{ Display = [string]$us[0].Usage; Insert = $ins; Kind = 'verb' })
    }
  } else {
    $verb = $done[0]
    $pos = $done.Count
    $pool = New-Object System.Collections.Generic.List[string]
    $moreAfter = @{}
    foreach ($u in @($Spec.Usages | Where-Object { $_.Tokens[0].Text -ieq $verb })) {
      $tk = @($u.Tokens)
      # The words already typed must fit this usage; a literal must match.
      $fits = $true
      $restAt = -1
      for ($i = 1; $i -lt $pos; $i++) {
        if ($restAt -ge 0) { break }
        if ($i -ge $tk.Count) { $fits = $false; break }
        if ($tk[$i].Kind -eq 'rest') { $restAt = $i; break }
        if ($tk[$i].Kind -eq 'literal' -and $tk[$i].Text -ine $done[$i]) { $fits = $false; break }
      }
      if (-not $fits) { continue }
      if (-not $hint) { $hint = [string]$u.Usage }
      if ($restAt -ge 0 -or $pos -ge $tk.Count) { continue }
      $slot = $tk[$pos]
      $cands = @()
      switch ($slot.Kind) {
        'literal' { $cands = @($slot.Text) }
        'choice'  { $cands = @($slot.Choices) }
        'value'   {
          if ($slot.Name -ieq 'player') { $cands = @($Players | Sort-Object) }
          elseif ($Spec.Values.ContainsKey($slot.Name)) { $cands = @($Spec.Values[$slot.Name]) }
        }
      }
      $after = ($pos + 1) -lt $tk.Count
      foreach ($c in $cands) {
        $pool.Add([string]$c)
        if ($after) { $moreAfter[([string]$c).ToLowerInvariant()] = $true }
      }
    }
    foreach ($c in (Select-RkMatching -Pool @($pool) -Typed $cur)) {
      $ins = $base + $c + $(if ($moreAfter.ContainsKey($c.ToLowerInvariant())) { ' ' } else { '' })
      if ($ins -ceq $Text) { continue }
      [void]$items.Add([pscustomobject]@{ Display = $c; Insert = $ins; Kind = 'arg' })
    }
  }

  # Lines already sent that start with what is typed, newest first - the
  # prediction PSReadLine draws from history. After the grammar's own rows, and
  # only a few: the grammar is the answer, history is a shortcut.
  if ($t) {
    $hseen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $n = 0
    for ($i = @($History).Count - 1; $i -ge 0 -and $n -lt 3; $i--) {
      $h = [string]$History[$i]
      if (-not $h -or $h.Length -le $t.Length) { continue }
      if (-not $h.StartsWith($t, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
      if (-not $hseen.Add($h)) { continue }
      if (@($items | Where-Object { $_.Insert.TrimEnd() -ieq $h }).Count -gt 0) { continue }
      [void]$items.Add([pscustomobject]@{ Display = $h; Insert = $h; Kind = 'history' })
      $n++
    }
  }

  return [pscustomobject]@{ Items = @($items | Select-Object -First $Max); Hint = $hint }
}

# ---- the WPF side -----------------------------------------------------------
# One popup per box, owned by this file. State is kept in a dictionary keyed by
# the TextBox, not in closures: rk-console's handlers run in the script scope
# and a GetNewClosure() scriptblock would not see this file's functions.
$script:RkCompleters = New-Object 'System.Collections.Generic.Dictionary[object,object]'
$script:RkCompleteHistory = New-Object System.Collections.ArrayList
$script:RkCompleterWindows = New-Object 'System.Collections.Generic.HashSet[object]'
$script:RkDriveModifiers = $null
$script:RkCompletePending = New-Object 'System.Collections.Generic.HashSet[object]'

function Add-RkCompleteHistory([string]$line) {
  $line = ([string]$line).Trim()
  if (-not $line) { return }
  [void]$script:RkCompleteHistory.Add($line)
  while ($script:RkCompleteHistory.Count -gt 200) { $script:RkCompleteHistory.RemoveAt(0) }
  foreach ($s in @($script:RkCompleters.Values)) { $s.HistIndex = $script:RkCompleteHistory.Count }
}

function Register-RkCompleter {
  # -Context returns @{ Spec; Players } each time the list is rebuilt, so the
  # player names are the roster as of this keystroke, not as of window open.
  param(
    [Parameter(Mandatory)][System.Windows.Controls.TextBox]$Box,
    [Parameter(Mandatory)][scriptblock]$Context,
    [System.Windows.Controls.Primitives.PlacementMode]$Placement = 'Top',
    [System.Windows.FrameworkElement]$ResourceHost = $null
  )
  $rh = $(if ($ResourceHost) { $ResourceHost } else { $Box })
  function _res([string]$key, $fallback) {
    $r = $null
    try { $r = $rh.TryFindResource($key) } catch { }
    if ($r) { return $r }
    return $fallback
  }
  $bc = New-Object System.Windows.Media.BrushConverter
  $surface = _res 'Surface2' ($bc.ConvertFromString('#222222'))
  $ink     = _res 'Ink'      ($bc.ConvertFromString('#EEEEEE'))
  $muted   = _res 'InkMuted' ($bc.ConvertFromString('#9A9A9A'))
  $accent  = _res 'Accent'   ($bc.ConvertFromString('#5EC8FF'))
  $mono    = _res 'Mono'     (New-Object System.Windows.Media.FontFamily('Consolas'))

  $hintTb = New-Object System.Windows.Controls.TextBlock
  $hintTb.FontFamily = $mono
  $hintTb.FontSize = 12
  $hintTb.Foreground = $muted
  $hintTb.Margin = '8,6,8,4'
  $hintTb.Visibility = 'Collapsed'

  $list = New-Object System.Windows.Controls.ListBox
  $list.FontFamily = $mono
  $list.FontSize = 13
  $list.Foreground = $ink
  $list.Background = [System.Windows.Media.Brushes]::Transparent
  $list.BorderThickness = '0'
  $list.MaxHeight = 280
  $list.Focusable = $false        # keyboard focus never leaves the box
  $list.DisplayMemberPath = 'Display'
  $list.Tag = $Box
  [System.Windows.Controls.ScrollViewer]::SetHorizontalScrollBarVisibility($list, 'Disabled')
  $itemStyle = New-Object System.Windows.Style([System.Windows.Controls.ListBoxItem])
  $itemStyle.Setters.Add((New-Object System.Windows.Setter([System.Windows.UIElement]::FocusableProperty, $false)))
  $itemStyle.Setters.Add((New-Object System.Windows.Setter([System.Windows.Controls.Control]::PaddingProperty, (New-Object System.Windows.Thickness(8, 2, 8, 2)))))
  $list.ItemContainerStyle = $itemStyle

  $stack = New-Object System.Windows.Controls.StackPanel
  [void]$stack.Children.Add($hintTb)
  [void]$stack.Children.Add($list)
  $border = New-Object System.Windows.Controls.Border
  $border.Background = $surface
  $border.BorderBrush = $accent
  $border.BorderThickness = '1'
  $border.Padding = '0,0,0,4'
  $border.Child = $stack

  $popup = New-Object System.Windows.Controls.Primitives.Popup
  $popup.PlacementTarget = $Box
  $popup.Placement = $Placement
  $popup.StaysOpen = $true
  $popup.AllowsTransparency = $true
  $popup.Child = $border

  $state = [pscustomobject]@{
    Box = $Box; Popup = $popup; List = $list; Hint = $hintTb; Context = $Context
    Items = @(); Navigated = $false; Suppress = $false
    HistIndex = $script:RkCompleteHistory.Count
  }
  $script:RkCompleters[$Box] = $state

  # Rebuilt one dispatcher turn LATER, not inside TextChanged: when the text is
  # set, TextChanged fires before the caret has moved to the end, and the
  # caret-at-end check below then closed the list on every keystroke (caught by
  # the -DriveKeys test, 2026-11-22). Suppress is read NOW - a history recall
  # sets it only for the duration of its own assignment.
  $Box.Add_TextChanged({
      param($s, $e)
      $st = $script:RkCompleters[$s]
      if (-not $st -or $st.Suppress) { return }
      [void]$script:RkCompletePending.Add($st)
      [void]$s.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Input, [action]{
          $todo = @($script:RkCompletePending)
          $script:RkCompletePending.Clear()
          foreach ($p in $todo) { Update-RkCompleter -State $p }
        })
    })
  $Box.Add_PreviewKeyDown({
      param($s, $e)
      $st = $script:RkCompleters[$s]
      # A key sent by -DriveKeys carries its modifiers here; the real keyboard
      # state would say "none" because nobody is holding Shift.
      $mods = $(if ($null -ne $script:RkDriveModifiers) { $script:RkDriveModifiers } else { [System.Windows.Input.Keyboard]::Modifiers })
      $key = $e.Key
      if ($key -eq [System.Windows.Input.Key]::System) { $key = $e.SystemKey }
      try { if (Invoke-RkCompleterKey -State $st -Key $key -Modifiers $mods) { $e.Handled = $true } } catch { }
    })
  $Box.Add_LostKeyboardFocus({ param($s, $e) Close-RkCompleter -State $script:RkCompleters[$s] })
  $list.Add_PreviewMouseLeftButtonUp({
      param($s, $e)
      $st = $script:RkCompleters[$s.Tag]
      $d = $e.OriginalSource -as [System.Windows.DependencyObject]
      while ($d -and -not ($d -is [System.Windows.Controls.ListBoxItem])) { $d = [System.Windows.Media.VisualTreeHelper]::GetParent($d) }
      if ($d) {
        $st.List.SelectedItem = $d.DataContext
        Invoke-RkCompleterAccept -State $st
        [void]$st.Box.Focus()
        $e.Handled = $true
      }
    })
  # A popup is its own window and does not follow its owner. Close it when the
  # owner moves or loses activation rather than leave it floating.
  $w = [System.Windows.Window]::GetWindow($Box)
  if ($w -and $script:RkCompleterWindows.Add($w)) {
    $w.Add_LocationChanged({ foreach ($s in @($script:RkCompleters.Values)) { Close-RkCompleter -State $s } })
    $w.Add_Deactivated({ foreach ($s in @($script:RkCompleters.Values)) { Close-RkCompleter -State $s } })
  }
  return $state
}

function Close-RkCompleter {
  param($State)
  if (-not $State) { return }
  $State.Popup.IsOpen = $false
  $State.Items = @()
  $State.Navigated = $false
}

function Update-RkCompleter {
  # Rebuild the list from the box. Only while the caret is at the end - the
  # grammar completes the last word, and offering it for a word in the middle
  # would replace the wrong one.
  param($State, [switch]$All)
  if (-not $State -or $State.Suppress) { return }
  $box = $State.Box
  if (-not $box.IsEnabled -or $box.CaretIndex -lt $box.Text.Length) { Close-RkCompleter -State $State; return }
  $ctx = $null
  try { $ctx = & $State.Context } catch { $ctx = $null }
  if (-not $ctx -or -not $ctx.Spec) { Close-RkCompleter -State $State; return }
  $r = Get-RkCompletions -Text $box.Text -Spec $ctx.Spec -Players @($ctx.Players) -History @($script:RkCompleteHistory) -All:$All
  $State.Items = @($r.Items)
  $State.Navigated = $false
  $State.List.ItemsSource = @($r.Items)
  if (@($r.Items).Count -gt 0) { $State.List.SelectedIndex = 0; $State.List.Visibility = 'Visible' }
  else { $State.List.Visibility = 'Collapsed' }
  $State.Hint.Text = [string]$r.Hint
  $State.Hint.Visibility = $(if ($r.Hint) { 'Visible' } else { 'Collapsed' })
  if (@($r.Items).Count -gt 0 -or $r.Hint) {
    $State.Popup.MinWidth = [Math]::Max(160, $box.ActualWidth)
    $State.Popup.IsOpen = $true
  } else {
    $State.Popup.IsOpen = $false
  }
}

function Set-RkCompleterText {
  param($State, [string]$Text, [switch]$Quiet)
  $State.Suppress = $true
  try { $State.Box.Text = $Text; $State.Box.CaretIndex = $Text.Length } finally { $State.Suppress = $false }
  if ($Quiet) { Close-RkCompleter -State $State } else { Update-RkCompleter -State $State }
}

function Invoke-RkCompleterAccept {
  param($State)
  $it = $State.List.SelectedItem
  if (-not $it -and @($State.Items).Count -gt 0) { $it = $State.Items[0] }
  if (-not $it) { return $false }
  # Straight on to the next argument's list: after "kick " the names are there.
  Set-RkCompleterText -State $State -Text ([string]$it.Insert)
  return $true
}

function Move-RkCompleterSelection {
  param($State, [int]$By)
  $n = @($State.Items).Count
  if ($n -eq 0) { return }
  $i = $State.List.SelectedIndex
  $i = (($i + $By) % $n + $n) % $n
  $State.List.SelectedIndex = $i
  $State.List.ScrollIntoView($State.List.SelectedItem)
  $State.Navigated = $true
}

function Invoke-RkCompleterKey {
  # Returns $true when the key was used here and must not reach the box (or the
  # box's own Enter handler). The keys and their meaning are in the header.
  param($State, [System.Windows.Input.Key]$Key, [System.Windows.Input.ModifierKeys]$Modifiers = 'None')
  if (-not $State -or -not $State.Box.IsEnabled) { return $false }
  $K = [System.Windows.Input.Key]
  $open = $State.Popup.IsOpen -and @($State.Items).Count -gt 0
  $shift = ($Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0
  $ctrl  = ($Modifiers -band [System.Windows.Input.ModifierKeys]::Control) -ne 0

  if ($Key -eq $K::Space -and $ctrl) { Update-RkCompleter -State $State -All; return $true }
  if ($Key -eq $K::Tab) {
    if ($shift) { if ($open) { Move-RkCompleterSelection -State $State -By -1 }; return $true }
    if (-not $open) {
      Update-RkCompleter -State $State -All
      # One candidate is the answer; several are a choice to show.
      if (@($State.Items).Count -eq 1) { [void](Invoke-RkCompleterAccept -State $State) }
      return $true
    }
    [void](Invoke-RkCompleterAccept -State $State)
    return $true
  }
  if ($Key -eq $K::Down) {
    if ($open) { Move-RkCompleterSelection -State $State -By 1; return $true }
    $h = $script:RkCompleteHistory
    if ($State.HistIndex -lt $h.Count) { $State.HistIndex++ }
    $txt = $(if ($State.HistIndex -lt $h.Count) { [string]$h[$State.HistIndex] } else { '' })
    Set-RkCompleterText -State $State -Text $txt -Quiet
    return $true
  }
  if ($Key -eq $K::Up) {
    if ($open) { Move-RkCompleterSelection -State $State -By -1; return $true }
    $h = $script:RkCompleteHistory
    if ($h.Count -eq 0) { return $true }
    if ($State.HistIndex -gt 0) { $State.HistIndex-- }
    Set-RkCompleterText -State $State -Text ([string]$h[$State.HistIndex]) -Quiet
    return $true
  }
  if ($Key -eq $K::Return) {
    if ($open -and $State.Navigated) { [void](Invoke-RkCompleterAccept -State $State); return $true }
    Close-RkCompleter -State $State
    return $false
  }
  if ($Key -eq $K::Escape) {
    if ($State.Popup.IsOpen) { Close-RkCompleter -State $State; return $true }
    return $false
  }
  return $false
}
