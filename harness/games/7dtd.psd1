# ============================================================
# 7 Days to Die dedicated server
# Data only. Requirements and open questions: docs\7DTD対応の要件定義.md, [R-114].
#
# ---- ONE INSTALL, SEVERAL CONFIGURATIONS -----------------------------------
# <project>\server holds one 7DaysToDieServer.exe. Vanilla and modded differ only
# in the -configfile they start with, and they share ServerPort and TelnetPort, so
# exactly one runs at a time. Each gets a thin ServerDir, <project>\rk\<config>,
# so that state, policy and crash history stay apart, and {leaf} (that folder's
# name) picks the matching files from the project. The folder name IS the
# configuration: rk\vanilla reads config\serverconfig_vanilla.xml.
#
# ---- THE LAUNCHER MUST STAY UP ---------------------------------------------
# The supervisor's loop waits on the launcher, so config\start_*.bat must stay up as
# long as the game does: it ends in `start "..." /wait 7DaysToDieServer.exe ...`.
# Without /wait it returns at once and the supervisor gives up about a second later
# with the game still running ([R-116], measured). Dropping `start` altogether is
# not the same fix: cmd.exe may not wait for an exe with a window of its own.
#
# ---- STOPPING: never force-kill --------------------------------------------
# 'shutdown' on the local telnet console is the only stop ever measured, and it
# saves. TelnetPassword stays empty, which is also what keeps the console on
# 127.0.0.1. A server with a password set makes the supervisor stand down rather
# than log in.
#
# ---- WHY tailLines ---------------------------------------------------------
# Unity prints 360 lines of memory statistics after OnApplicationQuit, in every
# run measured. With the default 60 lines a clean stop reads as 'unknown'.
# ============================================================
@{
  id          = '7dtd'
  displayName = '7 Days to Die dedicated server'
  perInstance = $true

  # Raised by the V-13 run on the real rk\modded instance. Nobody was connected:
  # what a real crash looks like (V-4) and say on a client (V-6) are still open.
  verified     = @{ layout = $true; launch = $true; stop = $true }
  verifiedNote = 'V-13: start, stop, start, stop on the real rk\modded instance, 2026-11-02. See docs\7DTD対応の要件定義.md.'

  provenance = @{
    logFile       = @{ by = 'measured'; on = '2026-11-02'; how = 'the real logs under logs\vanilla and logs\modded; output_log_*.txt excludes the boottest_ and coretest_ runs that share those folders' }
    ready         = @{ by = 'measured'; on = '2026-11-02'; how = 'both markers once each in all eight real logs (docs\test-runs\2026-11-02_7dtd-logs\tally_markers.out.txt)' }
    cleanShutdown = @{ by = 'measured'; on = '2026-11-02'; how = 'all four markers in all eight real logs, none before the shutdown command. Network and world teardown, so an autosave cannot print them' }
    exception     = @{ by = 'measured'; on = '2026-11-02'; how = 'the EXC level tag on real logs (probe_exception.out.txt). Needs (?m): the tail is matched as one string' }
    level         = @{ by = 'measured'; on = '2026-11-02'; how = 'every line carries a level tag; ERR, WRN and EXC profiled across all real logs' }
    connect       = @{ by = 'measured'; on = '2026-11-02'; how = 'GMSG joined / left, 20 of each across three real evenings' }
    processNames  = @{ by = 'measured'; on = '2026-11-02'; how = 'tasklist showed 7DaysToDieServer.exe on a running test server; the client is 7DaysToDie.exe' }
    port          = @{ by = 'measured'; on = '2026-11-02'; how = 'TCP LISTENING on the configured port, on a test server (ports_coretest.out.txt). 26900 itself not yet observed' }
    portProtocol  = @{ by = 'measured'; on = '2026-11-02'; how = 'TCP LISTENING on 0.0.0.0 on a test server; UDP is bound as well, TCP is the one with a state to read' }
    rules         = @{ by = 'measured'; on = '2026-11-02'; how = 'crash-rules-7dtd.psd1: both rules taken from boottest_20261031_1523.txt. No real crash has been seen' }
    launch        = @{ by = 'measured'; on = '2026-11-02'; how = 'real rk\modded, twice through the panel path: the supervisor saw it ready in about 45s. Replica, start /wait: came back from a kill in 31s. With no /wait it gave up about a second after launching' }
    stop          = @{ by = 'measured'; on = '2026-11-02'; how = 'real rk\modded, twice through STOP_SERVER: about 4s, main.ttw written, Clean stop, not restarted 40s later. Replica: shutdown over telnet in 5s, the same verdict' }
    broadcast     = @{ by = 'measured'; on = '2026-11-02'; how = 'say over telnet on a test server, Japanese text: the server log shows Chat to Global (coretest_20261102_154133.txt). Reaching a client screen is not measured (V-6)' }
  }

  detect = @{
    allOf = @('..\..\server\7DaysToDieServer.exe', '..\..\config\serverconfig_{leaf}.xml')
    anyOf = @('..\..\config\start_{leaf}.bat')
  }

  # The bat owns the log redirect and the -configfile. Rebuilding those here would
  # be a second place to edit.
  launch  = @{ kind = 'script'; script = '..\..\config\start_{leaf}.bat' }
  capture = @{ stdout = $false }

  stop = @{ kind = 'telnet'; command = 'shutdown'; timeoutSec = 180 }

  # 'say' has not been sent yet ([R-114] V-6). Inferred above, which keeps
  # dailyMaintenance blocked here. verified.stop keeps it off at run time too.
  broadcast = @{ kind = 'telnet'; format = 'say "{0}"' }

  process = @{
    # Exact name. The client is 7DaysToDie, and the operator plays on this machine.
    names           = @('7DaysToDieServer')
    # The identity of a run. See Get-RkProcessOwnership.
    commandLinePath = '..\..\config\serverconfig_{leaf}.xml'
    # Fallbacks. The settings file below wins for both.
    port            = 26900
    portProtocol    = 'tcp'
    telnetPort      = 8081
  }

  paths = @{
    settingsFile = '..\..\config\serverconfig_{leaf}.xml'
    logFile      = '..\..\logs\{leaf}\output_log_*.txt'
    logDir       = '..\..\logs\{leaf}'
    saveDir      = '..\..\data\{leaf}\Saves'
    # Empty until the place Unity writes a crash is known ([R-114] V-4).
    crashDirs    = @()
  }

  evidence = @{
    tailLines     = 500
    ready         = 'INF StartGame done|GameServer\.LogOn successful'
    cleanShutdown = 'INF \[NET\] ServerShutdown|INF SaveAndCleanupWorld|INF World\.Unload|INF OnApplicationQuit'
    exception     = '(?m)^\S+ [\d.]+ EXC '
    level         = '^\S+ [\d.]+ (ERR|WRN|EXC) '
    connect       = "GMSG: Player '(.+)' joined the game"
    disconnect    = "GMSG: Player '(.+)' left the game"
  }

  # Saves is copied before each restart. The generated world can be rebuilt from
  # its seed only while the version stays the same, so it is copied once. Mods stay
  # out: they come back from their sources and the deploy tool ([R-114] E).
  backup = @{
    dirs      = @('..\..\data\{leaf}\Saves')
    onceDirs  = @('..\..\data\{leaf}\GeneratedWorlds')
    keep      = 7
    minFreeGB = 10
  }

  # Written into profile.json by rk-setup. No crash report exists to wait for
  # ([R-114] D-7), an empty server is quiet for up to 56 minutes (D-9), and the
  # panel in the project is the window people use.
  profileDefaults = @{
    restartAfterUnknownExit = $true
    enableHangWatch         = $false
    enableConsoleWindow     = $false
  }

  rules   = 'crash-rules-7dtd.psd1'
  logscan = 'logscan-7dtd.psd1'
}
