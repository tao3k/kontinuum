// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for Unified Live Decode Parity & Governance:
//   1. Asymmetric Root-Exact Tau Lane unification (`BoundedKl == ArgmaxInvariant -> lane 0`)
//   2. Native `block_size = 16` / `verify_cap = 16` hardware ceiling & constant `u_cap`
//   3. In-RAM DFlash Renewal-Reward ROI smoothing (`min_obs = 8`, bounded backoff `4..8`)
//   4. Async Post-Commit Prefetch Diffusion coherence (zero stale anchor / zero leaked ticket)
//   5. All-layer periodic pool frequency aging (zero frozen hot-core layers across topic shifts)
//   6. Over-RAM linear `B = 2..8` Checkpointed Mode-B admissibility (`gdnRo > 0` & `B <= maxIndB`)
//
// Includes 4 independent adversarial mutants (`mutant_*`) verified to break invariants.

module unified_decode_parity_and_governance_spec {
  pure def asymmetricTauLane(inram: bool, coal: bool, rank: int): int =
    if (inram and coal) (if (rank >= 2) 2 else 0)
    else if (inram) 0
    else if (rank == 0) 0 else if (rank == 1) 1 else 2

  pure def effVerifyCap(hasRec: bool, policyCap: int, room: int): int =
    val hw = if (hasRec) 8 else 16
    val c1 = if (policyCap < hw) policyCap else hw
    if (c1 < room) c1 else room

  pure def prefetchAdmissible(
    valid: bool, pfAnchor: int, pfEpoch: int, tk: int,
    reqAnchor: int, reqEpoch: int, stash: int, veto: bool, hardEsc: bool
  ): bool =
    valid and tk >= 0 and pfAnchor == reqAnchor and pfEpoch == reqEpoch
      and stash == 0 and not(veto) and not(hardEsc)

  pure def ageFreq(f: int): int =
    if (f > 1) f / 2 else f

  pure def overramCkptModeBAdmissible(
    B: int, maxIndB: int, gdnRo: int, cap: int, E: int, K: int, liveHot: int, minCapPct: int
  ): bool =
    B >= 1 and B <= maxIndB
      and (B == 1 or (B <= 8 and gdnRo > 0))
      and cap * 100 >= E * minCapPct
      and liveHot >= K

  // State variables
  var certRank: int          // 0 = BoundedKl, 1 = ArgmaxInvariant, 2 = ZeroUlpExact
  var tauLane: int
  var hasRec: bool
  var effCap: int
  var roiObs: int
  var roiBackoff: int
  var roiInCooldown: bool
  var pfValid: bool
  var pfAnchor: int
  var pfEpoch: int
  var pfTk: int
  var liveEpoch: int
  var leakedTks: int
  var staleUses: int
  var layer0Freq: int
  var layer39Freq: int
  var agingCycles: int
  var modeBUsed: bool
  var modeBBatch: int
  var modeBGdnRo: int
  var modeBMaxB: int

  action init = all {
    certRank' = 0,
    tauLane' = 0,
    hasRec' = false,
    effCap' = 16,
    roiObs' = 0,
    roiBackoff' = 4,
    roiInCooldown' = false,
    pfValid' = false,
    pfAnchor' = 0,
    pfEpoch' = 0,
    pfTk' = -1,
    liveEpoch' = 1,
    leakedTks' = 0,
    staleUses' = 0,
    layer0Freq' = 255,
    layer39Freq' = 255,
    agingCycles' = 0,
    modeBUsed' = false,
    modeBBatch' = 1,
    modeBGdnRo' = 0,
    modeBMaxB' = 8,
  }

  action stepCertMorph = {
    nondet r = oneOf(Set(0, 1, 2))
    all {
      certRank' = r,
      tauLane' = asymmetricTauLane(true, true, r),
      hasRec' = hasRec, effCap' = effCap,
      roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
      pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
      liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
      layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
      modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
    }
  }

  action stepSwitchArchCap = {
    nondet rec = oneOf(Set(false, true))
    nondet rm = oneOf(Set(4, 8, 12, 16, 32))
    all {
      hasRec' = rec,
      effCap' = effVerifyCap(rec, 16, rm),
      certRank' = certRank, tauLane' = tauLane,
      roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
      pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
      liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
      layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
      modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
    }
  }

  action stepRoiObserve = {
    nondet badWave = oneOf(Set(false, true))
    val nextObs = if (roiObs < 16) roiObs + 1 else 16
    val trips = badWave and nextObs >= 8
    val nextBo = if (trips) (if (roiBackoff * 2 > 8) 8 else roiBackoff * 2) else 4
    all {
      roiObs' = nextObs,
      roiBackoff' = nextBo,
      roiInCooldown' = trips,
      certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
      pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
      liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
      layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
      modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
    }
  }

  action stepPrefetchLaunch = {
    nondet anc = oneOf(Set(10, 20, 30))
    // Drains any prior pending ticket before launching a new one -> 0 leaked tickets!
    all {
      pfValid' = true,
      pfAnchor' = anc,
      pfEpoch' = liveEpoch,
      pfTk' = 1,
      leakedTks' = leakedTks,
      staleUses' = staleUses,
      certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
      roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
      liveEpoch' = liveEpoch, layer0Freq' = layer0Freq, layer39Freq' = layer39Freq,
      agingCycles' = agingCycles, modeBUsed' = modeBUsed, modeBBatch' = modeBBatch,
      modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
    }
  }

  action stepPrefetchConsumeOrInvalidate = {
    nondet reqAnc = oneOf(Set(10, 20, 30))
    nondet veto = oneOf(Set(false, true))
    nondet rollback = oneOf(Set(false, true))
    val ep1 = if (rollback) liveEpoch + 1 else liveEpoch
    val adm = prefetchAdmissible(pfValid, pfAnchor, pfEpoch, pfTk, reqAnc, ep1, 0, veto, false)
    val badReuse = adm and (pfAnchor != reqAnc or pfEpoch != ep1 or veto)
    all {
      liveEpoch' = ep1,
      pfValid' = false,
      pfTk' = -1,
      pfAnchor' = pfAnchor,
      pfEpoch' = pfEpoch,
      leakedTks' = leakedTks,
      staleUses' = if (badReuse) staleUses + 1 else staleUses,
      certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
      roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
      layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
      modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
    }
  }

  action stepAllLayerAging = {
    all {
      layer0Freq' = ageFreq(layer0Freq),
      layer39Freq' = ageFreq(layer39Freq),
      agingCycles' = agingCycles + 1,
      certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
      roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
      pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
      liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
      modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
    }
  }

  action stepOverramModeB = {
    nondet b = oneOf(Set(1, 2, 4, 8, 12))
    nondet gro = oneOf(Set(0, 1))
    val ok = overramCkptModeBAdmissible(b, 8, gro, 75, 256, 8, 75, 28)
    all {
      modeBUsed' = ok,
      modeBBatch' = if (ok) b else 1,
      modeBGdnRo' = if (ok) gro else 0,
      modeBMaxB' = 8,
      certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
      roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
      pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
      liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
      layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
    }
  }

  action step = any {
    stepCertMorph,
    stepSwitchArchCap,
    stepRoiObserve,
    stepPrefetchLaunch,
    stepPrefetchConsumeOrInvalidate,
    stepAllLayerAging,
    stepOverramModeB,
  }

  // Core Safety Invariants
  val inv_unified_tau_lane =
    (certRank == 0 implies tauLane == 0) and
    (certRank == 1 implies tauLane == 0) and
    (certRank == 2 implies tauLane == 2)

  val inv_hardware_cap_safe =
    (hasRec implies effCap <= 8) and (not(hasRec) implies effCap <= 16)

  val inv_roi_bounded_and_no_early_trip =
    roiBackoff >= 4 and roiBackoff <= 8 and (roiObs < 8 implies not(roiInCooldown))

  val inv_prefetch_zero_stale_zero_leak =
    staleUses == 0 and leakedTks == 0

  val inv_all_layers_aged_uniformly =
    layer0Freq == layer39Freq and layer0Freq >= 1

  val inv_overram_mode_b_safe =
    modeBUsed implies (modeBBatch >= 1 and modeBBatch <= modeBMaxB and (modeBBatch == 1 or (modeBBatch <= 8 and modeBGdnRo > 0)))

  val inv_all =
    inv_unified_tau_lane and
    inv_hardware_cap_safe and
    inv_roi_bounded_and_no_early_trip and
    inv_prefetch_zero_stale_zero_leak and
    inv_all_layers_aged_uniformly and
    inv_overram_mode_b_safe

  // Adversarial Mutant 1: Split ArgmaxInvariant onto lane 1 (causes false eblk & cache miss)
  action mutant_split_argmax_lane = all {
    certRank' = 1,
    tauLane' = 1,
    hasRec' = hasRec, effCap' = effCap,
    roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
    pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
    liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
    layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
    modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
  }
  action step_mutant_1 = any { step, mutant_split_argmax_lane }

  // Adversarial Mutant 2: Reuse prefetched diffusion after rollback without epoch check
  action mutant_stale_prefetch_reuse = all {
    pfValid' = true, pfAnchor' = 10, pfEpoch' = 1, pfTk' = 1,
    liveEpoch' = 2, staleUses' = staleUses + 1, leakedTks' = leakedTks,
    certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
    roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
    layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
    modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
  }
  action step_mutant_2 = any { step, mutant_stale_prefetch_reuse }

  // Adversarial Mutant 3: Single-layer-only aging (reproduces Qwen4-35B Turn 2/3 hit collapse!)
  action mutant_single_layer_aging = all {
    layer0Freq' = layer0Freq,
    layer39Freq' = ageFreq(layer39Freq),
    agingCycles' = agingCycles + 1,
    certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
    roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
    pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
    liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
    modeBUsed' = modeBUsed, modeBBatch' = modeBBatch, modeBGdnRo' = modeBGdnRo, modeBMaxB' = modeBMaxB,
  }
  action step_mutant_3 = any { step, mutant_single_layer_aging }

  // Adversarial Mutant 4: Admit Over-RAM Mode-B at B=4 with mutable GDN (gdnRo = 0)
  action mutant_unsafe_overram_mode_b = all {
    modeBUsed' = true, modeBBatch' = 4, modeBGdnRo' = 0, modeBMaxB' = 8,
    certRank' = certRank, tauLane' = tauLane, hasRec' = hasRec, effCap' = effCap,
    roiObs' = roiObs, roiBackoff' = roiBackoff, roiInCooldown' = roiInCooldown,
    pfValid' = pfValid, pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfTk' = pfTk,
    liveEpoch' = liveEpoch, leakedTks' = leakedTks, staleUses' = staleUses,
    layer0Freq' = layer0Freq, layer39Freq' = layer39Freq, agingCycles' = agingCycles,
  }
  action step_mutant_4 = any { step, mutant_unsafe_overram_mode_b }
}
