// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Red-Blue Negative Mutation Suite (`[NEG-CAUGHT]`) for:
//   - `emmu_seqlock_directory_atomic_hydrate_spec.qnt`
//   - `cartridge_revocation_coherency_spec.qnt`
//
// Each module injects ONE surgical fault into the transition rules while
// keeping the exact safety invariant (`invAll`) intact. Every mutant MUST
// produce a counterexample violation under:
//   `quint run --main=<mutant> --max-samples=200 --max-steps=12 --invariant=invAll`

// =============================================================================
// Part A: EMMU Seqlock, Backward-Shift Directory & Probation Graduation Mutants
// =============================================================================

// FAULT [NEG-1]: Concurrent reader omits odd-seqlock retry guard during in-flight hydrate.
module neg_emmu_seqlock_skip_odd_guard {
  var dirSeq: int
  var dirWriterActive: bool
  var slabGen: int
  var dirGen: int
  var tornReads: int

  action init = all {
    dirSeq' = 0,
    dirWriterActive' = false,
    slabGen' = 1,
    dirGen' = 1,
    tornReads' = 0
  }

  action hydrateBegin = all {
    not(dirWriterActive),
    dirSeq' = dirSeq + 1,
    dirWriterActive' = true,
    slabGen' = slabGen + 1,
    dirGen' = dirGen,
    tornReads' = tornReads
  }

  // FAULT: omits `(dirSeq % 2 == 0)` retry guard -> accepts torn in-flight state!
  action buggyTranslateProbe = all {
    dirSeq' = dirSeq,
    dirWriterActive' = dirWriterActive,
    slabGen' = slabGen,
    dirGen' = dirGen,
    tornReads' = if (dirWriterActive or slabGen != dirGen) tornReads + 1 else tornReads
  }

  action step = any {
    hydrateBegin,
    buggyTranslateProbe
  }

  val invAll: bool =
    tornReads == 0 and
    (dirWriterActive implies (dirSeq % 2 == 1)) and
    (not(dirWriterActive) implies (dirSeq % 2 == 0))
}

// FAULT [NEG-2]: Revoke clears slot cell without removing its ghost key from directory.
module neg_emmu_revoke_leaves_ghost_key {
  var slotLive: bool
  var slotKey: int
  var dirHasKey: bool
  var dirCount: int
  var ghostL2Bypasses: int

  action init = all {
    slotLive' = true,
    slotKey' = 1,
    dirHasKey' = true,
    dirCount' = 1,
    ghostL2Bypasses' = 0
  }

  // FAULT: clears `slotLive` but leaves `dirHasKey = true` (ghost entry).
  action buggyRevoke = all {
    slotLive' = false,
    slotKey' = 0,
    dirHasKey' = dirHasKey,
    dirCount' = dirCount,
    ghostL2Bypasses' = ghostL2Bypasses
  }

  action probe = all {
    slotLive' = slotLive,
    slotKey' = slotKey,
    dirHasKey' = dirHasKey,
    dirCount' = dirCount,
    ghostL2Bypasses' = if (dirHasKey and not(slotLive)) ghostL2Bypasses + 1 else ghostL2Bypasses
  }

  action step = any {
    buggyRevoke,
    probe
  }

  val invAll: bool =
    ghostL2Bypasses == 0 and
    (dirHasKey implies slotLive)
}

// FAULT [NEG-3]: Linear-probing delete clears target bucket without Knuth Algorithm R backward-shift.
module neg_emmu_delete_skips_backward_shift {
  pure val DIR_CAP: int = 8
  pure val DIR_IDXS: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7)

  var dirKeys: int -> int
  var liveKeys: Set[int]

  pure def homeIdx(ekey: int): int = ekey % DIR_CAP

  pure def dirLookupIdx(dk: int -> int, ekey: int): int =
    range(0, DIR_CAP).foldl(-1, (found, step) =>
      if (found != -1) found
      else {
        val idx = (homeIdx(ekey) + step) % DIR_CAP
        val k = dk.get(idx)
        if (k == ekey) idx
        else if (k == 0) -2
        else -1
      }
    )

  action init = all {
    // Two colliding keys: key=1 (home=1, idx=1) and key=9 (home=1, idx=2).
    dirKeys' = DIR_IDXS.mapBy(i => if (i == 1) 1 else if (i == 2) 9 else 0),
    liveKeys' = Set(1, 9)
  }

  // FAULT: deletes key=1 by zeroing idx=1 without backward-shifting colliding key=9!
  action buggyDeleteWithoutShift = all {
    liveKeys.contains(1),
    dirKeys' = dirKeys.set(1, 0),
    liveKeys' = liveKeys.exclude(Set(1))
  }

  action step = buggyDeleteWithoutShift

  val invAll: bool =
    liveKeys.forall(k => dirLookupIdx(dirKeys, k) >= 0)
}

// FAULT [NEG-4]: Probation graduation omits `graduated` fast-exit, double-counting graduation.
module neg_emmu_double_graduation_toctou {
  pure val PROBATION_REQ: int = 3
  var cleanHits: int
  var graduated: bool
  var gradCountInCycle: int
  var doubleGraduations: int

  action init = all {
    cleanHits' = 2,
    graduated' = false,
    gradCountInCycle' = 0,
    doubleGraduations' = 0
  }

  // FAULT: omits `if (graduated)` fast-exit -> every hit >= PROBATION_REQ increments `gradCountInCycle`!
  action buggyConfirmHit = {
    val hits = cleanHits + 1
    val transitioned = hits >= PROBATION_REQ
    val nextCount = if (transitioned) gradCountInCycle + 1 else gradCountInCycle
    all {
      cleanHits' = hits,
      graduated' = transitioned,
      gradCountInCycle' = nextCount,
      doubleGraduations' = if (nextCount > 1) doubleGraduations + 1 else doubleGraduations
    }
  }

  action step = buggyConfirmHit

  val invAll: bool =
    doubleGraduations == 0 and
    gradCountInCycle == (if (graduated) 1 else 0)
}

// =============================================================================
// Part B: Cartridge Revocation, Seqlock & PackStore Non-Laundering Mutants
// =============================================================================

// FAULT [NEG-5]: SkillCartridgeBank lookup omits `bankSeq % 2 == 0` parity guard.
module neg_cartridge_seqlock_skip_even_check {
  var bankSeq: int
  var bankWriterActive: bool
  var tornCartridgeReads: int

  action init = all {
    bankSeq' = 0,
    bankWriterActive' = false,
    tornCartridgeReads' = 0
  }

  action beginWrite = all {
    not(bankWriterActive),
    bankSeq' = bankSeq + 1,
    bankWriterActive' = true,
    tornCartridgeReads' = tornCartridgeReads
  }

  // FAULT: omits `(bankSeq % 2 == 0)` check -> accepts while `bankWriterActive` is true!
  action buggyBankLookup = all {
    bankSeq' = bankSeq,
    bankWriterActive' = bankWriterActive,
    tornCartridgeReads' = if (bankWriterActive) tornCartridgeReads + 1 else tornCartridgeReads
  }

  action step = any {
    beginWrite,
    buggyBankLookup
  }

  val invAll: bool =
    tornCartridgeReads == 0 and
    (bankWriterActive implies (bankSeq % 2 == 1)) and
    (not(bankWriterActive) implies (bankSeq % 2 == 0))
}

// FAULT [NEG-6]: Foreign collapse lookup omits `fRevEpoch == dcForeignRevEpoch` check.
module neg_cartridge_foreign_revocation_escape {
  var trueForeignRevEpoch: int
  var dcForeignRevEpoch: int
  var fOcc: bool
  var fNs: int
  var fRevEpoch: int
  var staleForeignServes: int

  action init = all {
    trueForeignRevEpoch' = 1,
    dcForeignRevEpoch' = 1,
    fOcc' = true,
    fNs' = 1,
    fRevEpoch' = 1,
    staleForeignServes' = 0
  }

  action revokeForeign = all {
    trueForeignRevEpoch' = trueForeignRevEpoch + 1,
    dcForeignRevEpoch' = dcForeignRevEpoch + 1,
    fOcc' = fOcc,
    fNs' = fNs,
    fRevEpoch' = fRevEpoch,
    staleForeignServes' = staleForeignServes
  }

  // FAULT: serves foreign slot without checking `fRevEpoch == dcForeignRevEpoch`!
  action buggyLookupForeign = all {
    trueForeignRevEpoch' = trueForeignRevEpoch,
    dcForeignRevEpoch' = dcForeignRevEpoch,
    fOcc' = fOcc,
    fNs' = fNs,
    fRevEpoch' = fRevEpoch,
    staleForeignServes' =
      if (fOcc and fNs > 0 and fRevEpoch != trueForeignRevEpoch)
        staleForeignServes + 1
      else staleForeignServes
  }

  action step = any {
    revokeForeign,
    buggyLookupForeign
  }

  val invAll: bool = staleForeignServes == 0
}

// FAULT [NEG-7]: PackStore restart hydration launders foreign `diskFNs > 0` into host-native `0`.
module neg_cartridge_packstore_launders_foreign_ns {
  var trueForeignRevEpoch: int
  var diskFOcc: bool
  var diskFNs: int
  var diskFRevEpoch: int
  var fOcc: bool
  var fNs: int
  var packstoreLaunders: int

  action init = all {
    trueForeignRevEpoch' = 1,
    diskFOcc' = true,
    diskFNs' = 7,
    diskFRevEpoch' = 1,
    fOcc' = false,
    fNs' = 0,
    packstoreLaunders' = 0
  }

  // FAULT: drops `diskFNs` and rewrites `nextFNs = 0` (laundering foreign slot to host-native)!
  action buggyPackstoreHydrate = {
    val nextFNs = 0
    all {
      trueForeignRevEpoch' = trueForeignRevEpoch,
      diskFOcc' = diskFOcc,
      diskFNs' = diskFNs,
      diskFRevEpoch' = diskFRevEpoch,
      fOcc' = diskFOcc,
      fNs' = nextFNs,
      packstoreLaunders' =
        if (diskFOcc and diskFNs > 0 and (nextFNs == 0 or diskFRevEpoch != trueForeignRevEpoch))
          packstoreLaunders + 1
        else packstoreLaunders
    }
  }

  action step = buggyPackstoreHydrate

  val invAll: bool = packstoreLaunders == 0
}

// FAULT [NEG-8]: Semantic config hot-reload bumps `bridgePolicyEpoch` without propagating `dcPolicyEpoch`.
module neg_cartridge_bridge_policy_split_brain {
  var truePolicyEpoch: int
  var bridgePolicyEpoch: int
  var dcPolicyEpoch: int
  var policySplitBrainServes: int

  action init = all {
    truePolicyEpoch' = 1,
    bridgePolicyEpoch' = 1,
    dcPolicyEpoch' = 1,
    policySplitBrainServes' = 0
  }

  // FAULT: omits `dcPolicyEpoch' = nextPol` -> creates policy split-brain!
  action buggyHotReload = {
    val nextPol = truePolicyEpoch + 1
    all {
      truePolicyEpoch' = nextPol,
      bridgePolicyEpoch' = nextPol,
      dcPolicyEpoch' = dcPolicyEpoch,
      policySplitBrainServes' = policySplitBrainServes
    }
  }

  action step = buggyHotReload

  val invAll: bool = policySplitBrainServes == 0 and (dcPolicyEpoch == bridgePolicyEpoch)
}
