# ============================================================
# rk-ctrlc.ps1 - send Ctrl+C to the console a server runs in.
# Runs on PowerShell 7 (pwsh), started by Send-RkCtrlC in respawnkeeper.ps1.
#
# WHY THIS IS A SEPARATE, SHORT-LIVED PROCESS ([R-112], 2026-10-31)
#   Sending Ctrl+C means attaching to the target's console, and a process can be
#   attached to exactly one, so the sender has to FreeConsole first. Until
#   2026-10-31 the sender was the supervisor itself, which then had no console
#   for the rest of its life. Any host write after that throws "the handle is
#   invalid": PowerShell 7 draws a progress bar for a slow Remove-Item, so the
#   supervisor died at random moments after a stop (11 of 37 stops on the real
#   Valheim server). This process gives up its console instead, and exits.
#
# EXIT CODES
#   0  the signal was generated
#   2  could not attach to the target's console
#   3  GenerateConsoleCtrlEvent returned false
#   4  anything else failed
# ============================================================
param([Parameter(Mandatory)][int]$TargetPid)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# [Environment]::Exit and not `exit`: the host must not be touched once the
# console is gone, which is the whole reason this file exists.
try {
  Add-Type -Namespace 'Rk' -Name 'CtrlC' -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool AttachConsole(uint dwProcessId);
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool FreeConsole();
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetConsoleCtrlHandler(IntPtr handler, bool add);
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool GenerateConsoleCtrlEvent(uint dwCtrlEvent, uint dwProcessGroupId);
'@ | Out-Null
  [void][Rk.CtrlC]::FreeConsole()
  if (-not [Rk.CtrlC]::AttachConsole([uint32]$TargetPid)) { [Environment]::Exit(2) }
  [void][Rk.CtrlC]::SetConsoleCtrlHandler([IntPtr]::Zero, $true)
  # 0 = CTRL_C_EVENT, process group 0 = everything on the console attached above.
  if (-not [Rk.CtrlC]::GenerateConsoleCtrlEvent(0, 0)) { [Environment]::Exit(3) }
  [Threading.Thread]::Sleep(500)
  [Environment]::Exit(0)
} catch {
  [Environment]::Exit(4)
}
