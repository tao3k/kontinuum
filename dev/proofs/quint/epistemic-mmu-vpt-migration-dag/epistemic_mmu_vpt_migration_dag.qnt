// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Model for Autonomous Single-CB Cold-Tail VPT Migration
// (Atomic Shadow-Bank Hot-Swap) & Shared-Expert Critical-Path DAG Decoupling
// (`REQ-EMMU-72..73`).

module epistemic_mmu_vpt_migration_dag {
    val BANK_COUNT       : int = 2
    val N_EXPERTS        : int = 128
    val MIN_HOT_FLOOR    : int = 8
    val SH_SRAM_BYTES    : int = 15360
    val HALF_CORE_CAP    : int = 16384
    val ST_RMSNORM       : int = 0
    val ST_ROUTER        : int = 1
    val ST_COALESCE_SHGU : int = 2
    val ST_SPGU_SHDN     : int = 3
    val ST_SPARSE_DN     : int = 4
    val ST_REDUCE        : int = 5

    var activeBank       : int
    var shadowBank       : int
    var inflightWaveBank : int
    var waveInflight     : bool
    var migrationStaged  : bool
    var auditExact       : bool
    var hotExperts       : int
    var coldQ2Count      : int
    var tornReadSeen     : bool
    var dagHazardSeen    : bool

    pure def nextBank(b: int): int = (b + 1) % BANK_COUNT

    action init = all {
        activeBank'       = 0,
        shadowBank'       = 1,
        inflightWaveBank' = 0,
        waveInflight'     = false,
        migrationStaged'  = false,
        auditExact'       = false,
        hotExperts'       = 12,
        coldQ2Count'      = 0,
        tornReadSeen'     = false,
        dagHazardSeen'    = false
    }

    action stepLaunchWave = {
        val dagOk = (ST_RMSNORM < ST_ROUTER) and (ST_RMSNORM < ST_COALESCE_SHGU) and
                    (ST_ROUTER < ST_COALESCE_SHGU) and (ST_COALESCE_SHGU < ST_SPGU_SHDN) and
                    (ST_SPGU_SHDN < ST_SPARSE_DN) and (ST_SPARSE_DN < ST_REDUCE)
        all {
            not(waveInflight),
            activeBank'       = activeBank,
            shadowBank'       = shadowBank,
            inflightWaveBank' = activeBank,
            waveInflight'     = true,
            migrationStaged'  = migrationStaged,
            auditExact'       = auditExact,
            hotExperts'       = hotExperts,
            coldQ2Count'      = coldQ2Count,
            tornReadSeen'     = tornReadSeen,
            dagHazardSeen'    = (dagHazardSeen or not(dagOk))
        }
    }

    action stepCompleteWave = all {
        waveInflight,
        activeBank'       = activeBank,
        shadowBank'       = shadowBank,
        inflightWaveBank' = inflightWaveBank,
        waveInflight'     = false,
        migrationStaged'  = migrationStaged,
        auditExact'       = auditExact,
        hotExperts'       = hotExperts,
        coldQ2Count'      = coldQ2Count,
        tornReadSeen'     = tornReadSeen,
        dagHazardSeen'    = dagHazardSeen
    }

    action stepStageMigration = {
        nondet nhot = oneOf(Set(8, 12, 16, 24))
        val targetBank = nextBank(activeBank)
        val torn = waveInflight and (targetBank == inflightWaveBank)
        all {
            not(auditExact),
            not(migrationStaged),
            activeBank'       = activeBank,
            shadowBank'       = targetBank,
            inflightWaveBank' = inflightWaveBank,
            waveInflight'     = waveInflight,
            migrationStaged'  = true,
            auditExact'       = auditExact,
            hotExperts'       = nhot,
            coldQ2Count'      = N_EXPERTS - nhot,
            tornReadSeen'     = (tornReadSeen or torn),
            dagHazardSeen'    = dagHazardSeen
        }
    }

    action stepPublishShadowBank = all {
        migrationStaged,
        not(waveInflight),
        activeBank'       = shadowBank,
        shadowBank'       = nextBank(shadowBank),
        inflightWaveBank' = inflightWaveBank,
        waveInflight'     = false,
        migrationStaged'  = false,
        auditExact'       = auditExact,
        hotExperts'       = hotExperts,
        coldQ2Count'      = coldQ2Count,
        tornReadSeen'     = tornReadSeen,
        dagHazardSeen'    = dagHazardSeen
    }

    action stepToggleAudit = {
        nondet aud = oneOf(Set(true, false))
        all {
            not(waveInflight),
            not(migrationStaged),
            activeBank'       = activeBank,
            shadowBank'       = shadowBank,
            inflightWaveBank' = inflightWaveBank,
            waveInflight'     = false,
            migrationStaged'  = false,
            auditExact'       = aud,
            hotExperts'       = hotExperts,
            coldQ2Count'      = if (aud) 0 else coldQ2Count,
            tornReadSeen'     = tornReadSeen,
            dagHazardSeen'    = dagHazardSeen
        }
    }

    action step = any {
        stepLaunchWave,
        stepCompleteWave,
        stepStageMigration,
        stepPublishShadowBank,
        stepToggleAudit
    }

    val invNoTornRead      : bool = not(tornReadSeen)
    val invBanksDisjoint   : bool = activeBank != shadowBank
    val invAuditImmunity   : bool = auditExact implies (coldQ2Count == 0 and not(migrationStaged))
    val invHotProtected    : bool = hotExperts >= MIN_HOT_FLOOR and (hotExperts + coldQ2Count <= N_EXPERTS)
    val invDagSound        : bool = not(dagHazardSeen) and (SH_SRAM_BYTES <= HALF_CORE_CAP)

    val allInvariants : bool =
        invNoTornRead and
        invBanksDisjoint and
        invAuditImmunity and
        invHotProtected and
        invDagSound
}
