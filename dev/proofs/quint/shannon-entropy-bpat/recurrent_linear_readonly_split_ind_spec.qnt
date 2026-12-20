// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine verification for Linear & Tree Read-Only GDN Speculative
// Verify (`save-rec = 2`, `gdn-ro in {1, 2}`) unlocking Over-RAM Split-Indirect
// 1-CB on recurrent MoE models (`Qwen4-35B`).
//
// Verifies 3 independent adversarial mutants:
//   - M1_legacy_linear_locks_1cb: restricting `roGdn` to `isTree` locks linear B=2..8 out of 1-CB
//   - M2_skip_replay_on_full_accept: skipping replay when `roGdn = true` drops recurrent updates
//   - M3_ple_admitted_readonly: admitting PLE models breaks PLE state isolation

module recurrent_linear_readonly_split_ind_spec {

  pure def roGdnAdmissible(hasRec: bool, hasPle: bool, effN: int): bool =
    hasRec and not(hasPle) and effN > 1 and effN <= 8

  pure def gdnRoMode(hasRec: bool, isTree: bool, effN: int, saveRec: int): int =
    if (hasRec and effN >= 1 and effN <= 8 and (isTree or (effN > 1 and saveRec == 2)))
      (if (isTree) 2 else 1)
    else 0

  var step: int
  var hasRec: bool
  var hasPle: bool
  var isTree: bool
  var effN: int
  var nAcc: int
  var roGdn: bool
  var saveRec: int
  var roMode: int
  var splitIndDeclined: bool
  var replayed: bool
  var recStateVersion: int
  var expectedVersion: int

  action init = all {
    step' = 0,
    hasRec' = true,
    hasPle' = false,
    isTree' = false,
    effN' = 4,
    nAcc' = 2,
    roGdn' = true,
    saveRec' = 2,
    roMode' = 1,
    splitIndDeclined' = false,
    replayed' = true,
    recStateVersion' = 0,
    expectedVersion' = 0,
  }

  action stepWave = {
    nondet hr = Set(true, false).oneOf()
    nondet hp = Set(true, false).oneOf()
    nondet tr = Set(true, false).oneOf()
    nondet en = Set(1, 2, 4, 8, 12).oneOf()
    nondet na = Set(1, 2, 4, 8).oneOf()
    val effAcc = if (na <= en) na else en
    val ro = roGdnAdmissible(hr, hp, en)
    val sr = if (not(hr and en > 1)) 0 else (if (ro) 2 else 1)
    val rm = gdnRoMode(hr, tr, en, sr)
    val dec = hr and en > 1 and rm == 0
    val rep = hr and en > 1 and (ro or effAcc < en)
    val nextRec =
      if (not(hr)) recStateVersion
      else if (en == 1) recStateVersion + 1
      else if (ro) (if (rep) recStateVersion + effAcc else recStateVersion)
      else (if (rep) recStateVersion + effAcc else recStateVersion + en)
    val nextExp = if (hr) expectedVersion + effAcc else expectedVersion
    all {
      step' = step + 1,
      hasRec' = hr,
      hasPle' = hp,
      isTree' = tr,
      effN' = en,
      nAcc' = effAcc,
      roGdn' = ro,
      saveRec' = sr,
      roMode' = rm,
      splitIndDeclined' = dec,
      replayed' = rep,
      recStateVersion' = nextRec,
      expectedVersion' = nextExp,
    }
  }

  // Inv 1: Non-PLE recurrent B=2..8 (both linear and tree) NEVER declined by Split-Indirect
  val invLinearUnlocked =
    (hasRec and not(hasPle) and effN > 1 and effN <= 8) implies
      (roMode > 0 and not(splitIndDeclined))

  // Inv 2: PLE models never enter `roGdn`
  val invPleIsolated = hasPle implies not(roGdn)

  // Inv 3: Exact recurrent state conservation (zero dropped updates, zero double-updates)
  val invStateConservation = recStateVersion == expectedVersion

  val invAll = invLinearUnlocked and invPleIsolated and invStateConservation

  // Mutant 1: legacy `isTree` gate locks linear B=4 out of Split-Indirect 1-CB
  action mutant1LegacyLinearLocks1cb = all {
    step' = step + 1,
    hasRec' = true,
    hasPle' = false,
    isTree' = false,
    effN' = 4,
    nAcc' = 2,
    roGdn' = false,
    saveRec' = 1,
    roMode' = 0,
    splitIndDeclined' = true,
    replayed' = true,
    recStateVersion' = recStateVersion + 2,
    expectedVersion' = expectedVersion + 2,
  }

  // Mutant 2: skipping replay on full accept (`nAcc == effN`) under `roGdn = true` drops state update
  action mutant2SkipReplayFullAccept = all {
    step' = step + 1,
    hasRec' = true,
    hasPle' = false,
    isTree' = false,
    effN' = 4,
    nAcc' = 4,
    roGdn' = true,
    saveRec' = 2,
    roMode' = 1,
    splitIndDeclined' = false,
    replayed' = false,
    recStateVersion' = recStateVersion,
    expectedVersion' = expectedVersion + 4,
  }

  // Mutant 3: admitting PLE model into `roGdn` violates `invPleIsolated`
  action mutant3PleAdmitted = all {
    step' = step + 1,
    hasRec' = true,
    hasPle' = true,
    isTree' = false,
    effN' = 4,
    nAcc' = 2,
    roGdn' = true,
    saveRec' = 2,
    roMode' = 1,
    splitIndDeclined' = false,
    replayed' = true,
    recStateVersion' = recStateVersion + 2,
    expectedVersion' = expectedVersion + 2,
  }
}
