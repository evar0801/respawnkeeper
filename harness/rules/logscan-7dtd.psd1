# ============================================================
# respawnkeeper daily log-scan rules - 7 DAYS TO DIE
# Data only (Import-PowerShellDataFile).
#
# Every rule comes from the real logs in 7dtd-work\logs (vanilla and
# modded, V 3.4.0 b9), profiled 2026-11-02 by collapsing digits and counting the
# ERR / WRN / EXC lines. The ruler is evidence.level in games\7dtd.psd1: this game
# tags every line with a level, so nothing has to be guessed from wording.
#
#   class = 'benign'  - known harmless. Counted, folded into one line.
#   class = 'chronic' - a standing problem. Printed at the TOP.
#   class = 'notable' - known, worth a look when the count moves.
#   (no rule)         - unknown. Listed in full, because unknown is the point.
#
# ORDER MATTERS: the first rule whose pattern matches wins.
# Keep player names, ids and addresses out of this file: it has a public copy.
# ============================================================
@{
  rules = @(

    # ---- chronic -----------------------------------------------------------
    @{
      id = '7dtd-mod-init-failed'
      class = 'chronic'
      pattern = 'Failed initializing ModAPI instance on mod'
      title = 'A mod failed to start'
      note = 'The server keeps running with that mod half-loaded. Seen on the first modded boot, fixed in the modded data folder (SD-014). Back again means a game or mod update.'
    },
    @{
      id = '7dtd-harmony-patch-failed'
      class = 'chronic'
      pattern = 'Patching exception in method'
      title = 'A mod patch does not fit this game version'
      note = 'Same cause as above: a Harmony patch aimed at a method this version does not have.'
    },

    # ---- notable -----------------------------------------------------------
    @{
      id = '7dtd-decorate-chunk'
      class = 'notable'
      pattern = 'DecorateChunkOverlapping'
      title = 'A chunk failed to decorate'
      note = 'Exceptions inside world decoration. The server survived every one seen so far. A rising count on one world is worth a look.'
    },
    @{
      id = '7dtd-dropped-package'
      class = 'notable'
      pattern = 'dropping package'
      title = 'A network package was dropped'
      note = 'Once in the sample. A burst would mean a client on a different version or mod set.'
    },

    # ---- benign: every boot or every session, nothing to do ----------------
    @{
      id = '7dtd-eos-relogin'
      class = 'benign'
      pattern = '\[EOS\] \[LogEOS'
      title = 'Epic Online Services noise'
      note = 'DeviceId already exists, local cache cleanup, messaging reconnects. Printed by every refresh of the login.'
    },
    @{
      id = '7dtd-xbl-uninit'
      class = 'benign'
      pattern = 'E_XBL_NOT_INITIALIZED'
      title = 'Xbox Live is not initialised at shutdown'
      note = 'Printed once by every clean stop. A dedicated server never started it.'
    },
    @{
      id = '7dtd-falling-block'
      class = 'benign'
      pattern = 'AddFallingBlock stab|EntityFallingBlock'
      title = 'Falling block bookkeeping'
      note = 'By far the most common line in the sample, and it follows blocks breaking near entities.'
    },
    @{
      id = '7dtd-weapon-transform'
      class = 'benign'
      pattern = "Transform 'Attachments' not found in weapon prefab"
      title = 'A held item has no attachment point'
      note = 'Jars, parcels and sacks. Cosmetic.'
    },
    @{
      id = '7dtd-multiblock-terrain'
      class = 'benign'
      pattern = 'SetTerrainAlignmentDirty failed'
      title = 'Multi-block terrain alignment'
      note = 'Regular in the sample.'
    },
    @{
      id = '7dtd-props-vector'
      class = 'benign'
      pattern = '\[PROPS\] ActionTarget implicitly converted'
      title = 'Item property conversion warning'
      note = 'Printed while the game loads its own data.'
    },
    @{
      id = '7dtd-lock-keepopen'
      class = 'benign'
      pattern = '\[LockManager\] Keep Open request'
      title = 'Lock keep-open with no lock held'
      note = 'Regular while people play.'
    },
    @{
      id = '7dtd-invalid-entity'
      class = 'benign'
      pattern = 'with invalid entityId'
      title = 'Position update for an entity already gone'
      note = 'Regular while people play.'
    },
    @{
      id = '7dtd-xml-patch'
      class = 'benign'
      pattern = 'XML patch for .* from mod'
      title = 'A mod XML patch found nothing to change'
      note = 'Modded only: NEW GENESIS UI patches that miss the Project Z screens (SD-014).'
    },
    @{
      id = '7dtd-airdrop-notice'
      class = 'benign'
      pattern = 'Next Airdrop:'
      title = 'Next airdrop time'
      note = 'Informational, printed at WRN level.'
    },
    @{
      id = '7dtd-save-folder-new'
      class = 'benign'
      pattern = 'save folder does not exist'
      title = 'First write of a save folder'
      note = 'A new world or a test boot.'
    },
    @{
      id = '7dtd-world-misc'
      class = 'benign'
      pattern = 'HighwayPlanner gateway|Trader teleport|fell off the world|RecalculateCell|AstarVoxelGrid CheckHeights|SpawnMarkerPartsAndPrefabs|ItemClassWildChicken'
      title = 'World generation and simulation chatter'
      note = 'Low counts, no effect seen.'
    }
  )
}
