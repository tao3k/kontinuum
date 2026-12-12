// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Model for Tiered Mixed-Precision VPT Strata & Open N-Bank
// Disjoint Async Overlapped Mega-Wave Pipeline (`REQ-EMMU-70..71`).

module epistemic_mmu_tiered_vpt_ring {
    val N_EXPERTS        : int = 128
    val MIN_HOT_FLOOR    : int = 8
    val HOT_BLK32_BYTES  : int = 18
    val COLD_BLK32_BYTES : int = 10
    val MIN_HEADROOM_MIB : int = 4096
    val PER_BANK_WS_MIB  : int = 128

    var nBanks         : int
    var nextEpoch      : int
    var inflightEpochs : Set[int]
    var liveAvailMib   : int
    var osPressure     : int
    var auditExact     : bool
    var nHotExperts    : int
    var coldBlkBytes   : int
    var collisionSeen  : bool

    pure def slotOf(ep: int, nb: int): int = ep % nb

    action init = all {
        nBanks'         = 2,
        nextEpoch'      = 0,
        inflightEpochs' = Set(),
        liveAvailMib'   = 12288,
        osPressure'     = 0,
        auditExact'     = false,
        nHotExperts'    = 12,
        coldBlkBytes'   = COLD_BLK32_BYTES,
        collisionSeen'  = false
    }

    action stepConfig = {
        nondet avail = oneOf(Set(3072, 4608, 6144, 8192, 12288, 16384))
        nondet press = oneOf(Set(0, 1, 2, 3))
        nondet audit = oneOf(Set(true, false))
        nondet nhot  = oneOf(Set(8, 12, 16, 24))
        nondet nbReq = oneOf(Set(2, 3, 4))
        val canResize = size(inflightEpochs) == 0 and (avail >= MIN_HEADROOM_MIB + nbReq * PER_BANK_WS_MIB)
        val effNb     = if (canResize) nbReq else nBanks
        all {
            nBanks'         = effNb,
            nextEpoch'      = nextEpoch,
            inflightEpochs' = inflightEpochs,
            liveAvailMib'   = avail,
            osPressure'     = press,
            auditExact'     = audit,
            nHotExperts'    = nhot,
            coldBlkBytes'   = if (audit) HOT_BLK32_BYTES else COLD_BLK32_BYTES,
            collisionSeen'  = collisionSeen
        }
    }

    action stepDispatchWave = {
        val infl   = size(inflightEpochs)
        val okMem  = (liveAvailMib >= MIN_HEADROOM_MIB + nBanks * PER_BANK_WS_MIB)
        val okPres = (osPressure < 2) or (infl == 0)
        val mySlot = slotOf(nextEpoch, nBanks)
        val conflict = inflightEpochs.exists(ep => slotOf(ep, nBanks) == mySlot)
        all {
            infl < nBanks,
            okMem,
            okPres,
            nBanks'         = nBanks,
            nextEpoch'      = nextEpoch + 1,
            inflightEpochs' = inflightEpochs.union(Set(nextEpoch)),
            liveAvailMib'   = liveAvailMib,
            osPressure'     = osPressure,
            auditExact'     = auditExact,
            nHotExperts'    = nHotExperts,
            coldBlkBytes'   = coldBlkBytes,
            collisionSeen'  = (collisionSeen or conflict)
        }
    }

    action stepAwaitOldest = {
        val oldest = nextEpoch - size(inflightEpochs)
        all {
            size(inflightEpochs) > 0,
            inflightEpochs.contains(oldest),
            nBanks'         = nBanks,
            nextEpoch'      = nextEpoch,
            inflightEpochs' = inflightEpochs.exclude(Set(oldest)),
            liveAvailMib'   = liveAvailMib,
            osPressure'     = osPressure,
            auditExact'     = auditExact,
            nHotExperts'    = nHotExperts,
            coldBlkBytes'   = coldBlkBytes,
            collisionSeen'  = collisionSeen
        }
    }

    action step = any {
        stepConfig,
        stepDispatchWave,
        stepAwaitOldest
    }

    val invNoBankCollision : bool = not(collisionSeen)
    val invInflightBound   : bool = size(inflightEpochs) <= nBanks and nBanks >= 2 and nBanks <= 4
    val invAuditImmunity   : bool = auditExact implies (coldBlkBytes == HOT_BLK32_BYTES)
    val invHotFloor        : bool = nHotExperts >= MIN_HOT_FLOOR and nHotExperts <= N_EXPERTS
    val invFootprintBound  : bool = (nHotExperts * HOT_BLK32_BYTES + (N_EXPERTS - nHotExperts) * coldBlkBytes) <= (N_EXPERTS * HOT_BLK32_BYTES)

    val allInvariants : bool =
        invNoBankCollision and
        invInflightBound and
        invAuditImmunity and
        invHotFloor and
        invFootprintBound
}
