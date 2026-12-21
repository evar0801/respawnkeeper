# ============================================================
# respawnkeeper Tier1 crash rule table - 7 DAYS TO DIE  (LLM-FREE)
# Data only. Loaded with Import-PowerShellDataFile by rk-diagnose.ps1.
#
# NO REAL CRASH HAS BEEN SEEN YET. Every run in the logs ended in a telnet
# 'shutdown' ([R-114]), so this table does not know how the game dies. These two
# rules come from the one real failure there is: the mod runtime refusing to start
# on 2026-10-31 (logs\modded\boottest_20261031_1523.txt, DECISIONS SD-014 in the
# 7dtd-work). The server kept running through it, so these name a cause
# when a modded server misbehaves; they do not describe a crash.
#
# EVERY RULE IS scope = 'log': this table has no crash report to read, because the
# place Unity writes one is unconfirmed ([R-114] V-4).
#
# EVERY RULE IS autoFixable = $false, action = 'HALT'. What runs unattended on this
# game is a restart and nothing else. QUARANTINE_MOD moves a *.jar, and a 7DTD mod
# is a folder.
#
# Add a rule only from a real failure. Keep player names, ids and addresses out of
# the evidence strings: this repository has a public copy.
# ============================================================
@{
  rules = @(

  @{
    id          = '7dtd-mod-init-failed'
    softFork    = 'none'
    softForkNote = 'a mod did not start; the fix belongs to whoever owns that mod'
    priority    = 10
    title       = 'A mod failed to initialise'
    scope       = 'log'
    pattern     = 'Failed initializing ModAPI instance on mod'
    action      = 'HALT'
    target      = 'none'
    autoFixable = $false
    severity    = 'blocker'
    evidence    = 'boottest_20261031_1523.txt: "[MODS] Failed initializing ModAPI instance on mod ..."'
    note        = 'The server stays up with that mod half-loaded. Usually a mod built for another game version: compare the "INF Version:" line with what the mod says it supports.'
  },

  @{
    id          = '7dtd-harmony-patch-failed'
    softFork    = 'none'
    softForkNote = 'a Harmony patch targets a method this game version does not have'
    priority    = 11
    title       = 'A mod patch does not fit this game version'
    scope       = 'log'
    pattern     = 'Patching exception in method'
    action      = 'HALT'
    target      = 'none'
    autoFixable = $false
    severity    = 'blocker'
    evidence    = 'boottest_20261031_1523.txt: "EXC Patching exception in method null ---> Undefined target method for patch method ..."'
    note        = 'Seen once, fixed in the modded data folder. After a game update expect it again.'
  }

  )
}
