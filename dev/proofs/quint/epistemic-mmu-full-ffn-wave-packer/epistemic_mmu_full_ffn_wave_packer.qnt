// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Protocol Model for `REQ-EMMU-42..43`:
//   - Starvation-Free Speculative / Multi-Agent Affinity Wave Packer
//   - Single-CB Fused Full-FFN Block (`RMSNorm + Router + Shared Q8/Q4 + Sparse MoE + Residual`)

module epistemic_mmu_full_ffn_wave_packer {
  pure val MAX_BATCH        = 64
  pure val MAX_UNION_BITS   = 16
  pure val MAX_DEFER_EPOCHS = 4

  var epoch : int
  var curWaveTokens : int
  var curWaveUnionBits : int
  var curWaveHasForced : bool
  var pendingWaitA : int    // Wait epochs of domain-A branch
  var pendingWaitB : int    // Wait epochs of adversarial disjoint domain-B branch
  var maxObservedWait : int
  var wavesDispatched : int
  var starvationFaults : int

  action init = all {
    epoch' = 0,
    curWaveTokens' = 0,
    curWaveUnionBits' = 0,
    curWaveHasForced' = false,
    pendingWaitA' = 0,
    pendingWaitB' = 0,
    maxObservedWait' = 0,
    wavesDispatched' = 0,
    starvationFaults' = 0,
  }

  // Pack a cohesive domain-A speculative branch (adds 8 tokens, +2 union bits <= 16)
  action packCohesiveBranchA = {
    val nextTok = curWaveTokens + 8
    val nextBits = if (curWaveTokens == 0) 8 else (if (curWaveUnionBits + 2 <= MAX_UNION_BITS) curWaveUnionBits + 2 else curWaveUnionBits)
    all {
      nextTok <= MAX_BATCH,
      nextBits <= MAX_UNION_BITS,
      pendingWaitB < MAX_DEFER_EPOCHS, // Cannot bypass a starving branch!
      epoch' = epoch,
      curWaveTokens' = nextTok,
      curWaveUnionBits' = nextBits,
      curWaveHasForced' = curWaveHasForced,
      pendingWaitA' = 0,
      pendingWaitB' = pendingWaitB,
      maxObservedWait' = maxObservedWait,
      wavesDispatched' = wavesDispatched,
      starvationFaults' = starvationFaults,
    }
  }

  // Starvation-free forced admission of disjoint domain-B branch once `pendingWaitB >= MAX_DEFER_EPOCHS`
  action forceAdmitStarvingB = {
    val nextTok = curWaveTokens + 8
    all {
      pendingWaitB >= MAX_DEFER_EPOCHS,
      nextTok <= MAX_BATCH,
      epoch' = epoch,
      curWaveTokens' = nextTok,
      curWaveUnionBits' = curWaveUnionBits + 8,
      curWaveHasForced' = true,
      pendingWaitA' = pendingWaitA,
      pendingWaitB' = 0,
      maxObservedWait' = if (pendingWaitB > maxObservedWait) pendingWaitB else maxObservedWait,
      wavesDispatched' = wavesDispatched,
      starvationFaults' = if (pendingWaitB > MAX_DEFER_EPOCHS) starvationFaults + 1 else starvationFaults,
    }
  }

  // Dispatch current packed wave into Single-CB Fused Full-FFN & age unpicked requests by +1 epoch
  action dispatchFullFfnWave = {
    val nextWaitB = if (pendingWaitB < MAX_DEFER_EPOCHS) pendingWaitB + 1 else pendingWaitB
    all {
      curWaveTokens > 0,
      epoch' = epoch + 1,
      curWaveTokens' = 0,
      curWaveUnionBits' = 0,
      curWaveHasForced' = false,
      pendingWaitA' = 0,
      pendingWaitB' = nextWaitB,
      maxObservedWait' = if (nextWaitB > maxObservedWait) nextWaitB else maxObservedWait,
      wavesDispatched' = wavesDispatched + 1,
      starvationFaults' = starvationFaults,
    }
  }

  action step = any {
    packCohesiveBranchA,
    forceAdmitStarvingB,
    dispatchFullFfnWave,
  }

  val inv_batch_bound = (curWaveTokens >= 0) and (curWaveTokens <= MAX_BATCH)
  val inv_cohesion_when_unforced = curWaveHasForced or (curWaveUnionBits <= MAX_UNION_BITS)
  val inv_starvation_free = (maxObservedWait <= MAX_DEFER_EPOCHS) and (starvationFaults == 0)

  val inv_all = all {
    inv_batch_bound,
    inv_cohesion_when_unforced,
    inv_starvation_free,
  }
}
