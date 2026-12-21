# Which Tier1 rule each recorded crash report must match. Read by
# Invoke-SelfTest.ps1 (group 2) and Measure-JevHint.ps1 (Jev calibration).
# Data only - no code.
@{
  cases = @(
    @{ file = 'pkc-invalid-mod-file.txt';   rule = 'fml-invalid-mod-file';        action = 'QUARANTINE_MOD' },
    @{ file = 'pkc-missing-dependency.txt'; rule = 'fml-missing-dependency';      action = 'HALT' },
    @{ file = 'pkc-incompatible-mods.txt';  rule = 'fml-incompatible-mods';       action = 'HALT' },
    @{ file = 'pkc-mixin-cascade.txt';      rule = 'fml-mixin-apply-failed';      action = 'QUARANTINE_MOD' },
    @{ file = 'fc8-dist-client-class.txt';  rule = 'dist-client-class-on-server'; action = 'QUARANTINE_MOD' },
    @{ file = 'fc8-config-load-failed.txt'; rule = 'config-load-failed';          action = 'RESET_CONFIG' },
    @{ file = 'fc8-ticking-entity.txt';     rule = 'ticking-entity-npe';          action = 'HALT' },
    @{ file = 'fc8-hang-watchdog.txt';      rule = 'server-hang-watchdog';        action = 'RESTART' },
    @{ file = 'fc8-nosuchmethod.txt';       rule = 'nosuchmethod-mod-api-drift';  action = 'HALT' },
    @{ file = 'fc8-own-mod-class.txt';      rule = 'missing-class-own-mod';       action = 'HALT' },
    @{ file = 'fc8-failed-init.txt';        rule = 'failed-to-initialize-server'; action = 'HALT' }
  )
}
