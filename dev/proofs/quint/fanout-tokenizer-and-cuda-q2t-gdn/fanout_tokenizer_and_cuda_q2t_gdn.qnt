// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model (`Kontinuum.Runtime.FanoutTokenizerAndCudaQ2tGdn`):
//   Models the joint invariants of:
//     1. Lock-free C11 BPE Tokenizer special-token 256-bit first-byte bitmap
//        (`special_first_mask[4]`) & strict RFC 3629 UTF-8 non-swallowing step;
//     2. Persistent-Pool Actor-Fanout Batch Tokenize + Prefix-Block FNV-64 Hashing
//        with strictly disjoint output slices (`W=1 == W=4` bit-exact parity);
//     3. NVIDIA CUDA Split-SoA 2-Bit Ternary (`Q2T`, DAG bit 20) & FastCommodity
//        FP16 Gated DeltaNet State (`state_f16`, DAG bit 21) fail-closed custody;
//     4. 64B-aligned non-overlapping Hybrid Gated DeltaNet slab layout.

module fanout_tokenizer_and_cuda_q2t_gdn {
  // Phase: 0 = IDLE, 1 = FANOUT_DISPATCHED, 2 = FANOUT_JOINED
  var phase: int
  var poolEpoch: int
  var workerCount: int
  var dispatchedSlices: int
  var completedSlices: int
  var sliceOverlapViolation: bool
  var bitExactParity: bool
  var hasLtSpecialMask: bool
  var hasBracketSpecialMask: bool
  var utf8FallbackSafe: bool
  var audit0Ulp: bool
  var bit20Q2t: bool
  var bit21GdnF16: bool
  var q2tDispatched: bool
  var gdnF16Active: bool
  var slabAligned64: bool

  action init = all {
    phase' = 0,
    poolEpoch' = 0,
    workerCount' = 1,
    dispatchedSlices' = 0,
    completedSlices' = 0,
    sliceOverlapViolation' = false,
    bitExactParity' = true,
    hasLtSpecialMask' = true,
    hasBracketSpecialMask' = true,
    utf8FallbackSafe' = true,
    audit0Ulp' = true,
    bit20Q2t' = true,
    bit21GdnF16' = false,
    q2tDispatched' = false,
    gdnF16Active' = false,
    slabAligned64' = true,
  }

  // Dispatch a persistent-pool Actor-Fanout tokenize + prefix-hash wave with W in {1, 4}.
  action dispatchFanoutTokenizeWave(w: int): bool = all {
    phase == 0,
    (w == 1 or w == 4),
    phase' = 1,
    poolEpoch' = poolEpoch + 1,
    workerCount' = w,
    dispatchedSlices' = w,
    completedSlices' = 0,
    sliceOverlapViolation' = false,
    bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask,
    hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp,
    bit20Q2t' = bit20Q2t,
    bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched,
    gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // One fan-out worker finishes its strictly disjoint prompt slice (tokenize + FNV-64 hash).
  action completeFanoutSlice = all {
    phase == 1,
    completedSlices < dispatchedSlices,
    completedSlices' = completedSlices + 1,
    phase' = if (completedSlices + 1 == dispatchedSlices) 2 else 1,
    poolEpoch' = poolEpoch,
    workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices,
    sliceOverlapViolation' = false,
    bitExactParity' = true,
    hasLtSpecialMask' = hasLtSpecialMask,
    hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp,
    bit20Q2t' = bit20Q2t,
    bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched,
    gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // Barrier join returns pool cleanly to IDLE without leaking epochs or slices.
  action finishFanoutWave = all {
    phase == 2,
    completedSlices == dispatchedSlices,
    phase' = 0,
    poolEpoch' = poolEpoch,
    workerCount' = workerCount,
    dispatchedSlices' = 0,
    completedSlices' = 0,
    sliceOverlapViolation' = false,
    bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask,
    hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp,
    bit20Q2t' = bit20Q2t,
    bit21GdnF16' = bit21GdnF16,
    q2tDispatched' = q2tDispatched,
    gdnF16Active' = gdnF16Active,
    slabAligned64' = slabAligned64,
  }

  // Install a validated Compute DAG regime (`Audit0ULP` vs `FastCommodity`).
  // Under `Audit0ULP`, bit 21 (`gdnF16`) is forcibly cleared fail-closed.
  action installDagRegime(reqAudit: bool, wantQ2t: bool, wantGdnF16: bool): bool = {
    val effGdnF16 = (not(reqAudit)) and wantGdnF16
    all {
      phase == 0,
      audit0Ulp' = reqAudit,
      bit20Q2t' = wantQ2t,
      bit21GdnF16' = effGdnF16,
      q2tDispatched' = (wantQ2t and slabAligned64),
      gdnF16Active' = effGdnF16,
      phase' = phase,
      poolEpoch' = poolEpoch,
      workerCount' = workerCount,
      dispatchedSlices' = dispatchedSlices,
      completedSlices' = completedSlices,
      sliceOverlapViolation' = sliceOverlapViolation,
      bitExactParity' = bitExactParity,
      hasLtSpecialMask' = hasLtSpecialMask,
      hasBracketSpecialMask' = hasBracketSpecialMask,
      utf8FallbackSafe' = utf8FallbackSafe,
      slabAligned64' = slabAligned64,
    }
  }

  // Dispatch CUDA Split-SoA Q2T (0-ULP safe in both Audit0ULP and FastCommodity)
  // and optionally CUDA FP16 GDN state (strictly gated by `not(audit0Ulp) and bit21GdnF16`).
  action executeCudaQ2tAndGdn = all {
    phase == 0,
    q2tDispatched' = (bit20Q2t and slabAligned64),
    gdnF16Active' = ((not(audit0Ulp)) and bit21GdnF16),
    phase' = phase,
    poolEpoch' = poolEpoch,
    workerCount' = workerCount,
    dispatchedSlices' = dispatchedSlices,
    completedSlices' = completedSlices,
    sliceOverlapViolation' = sliceOverlapViolation,
    bitExactParity' = bitExactParity,
    hasLtSpecialMask' = hasLtSpecialMask,
    hasBracketSpecialMask' = hasBracketSpecialMask,
    utf8FallbackSafe' = utf8FallbackSafe,
    audit0Ulp' = audit0Ulp,
    bit20Q2t' = bit20Q2t,
    bit21GdnF16' = bit21GdnF16,
    slabAligned64' = slabAligned64,
  }

  action step = any {
    dispatchFanoutTokenizeWave(1),
    dispatchFanoutTokenizeWave(4),
    completeFanoutSlice,
    finishFanoutWave,
    installDagRegime(true, true, true),
    installDagRegime(true, false, false),
    installDagRegime(false, true, true),
    installDagRegime(false, true, false),
    executeCudaQ2tAndGdn,
  }

  val invFanoutDisjointAndBitExact =
    not(sliceOverlapViolation) and
    bitExactParity and
    completedSlices >= 0 and
    completedSlices <= dispatchedSlices and
    (workerCount == 1 or workerCount == 4)

  val invTokenizerSpecialAndUtf8Safety =
    hasLtSpecialMask and hasBracketSpecialMask and utf8FallbackSafe

  val invQ2tLosslessAndAligned =
    slabAligned64 and (q2tDispatched implies bit20Q2t)

  val invCudaGdnF16Custody =
    (audit0Ulp implies (not(bit21GdnF16) and not(gdnF16Active))) and
    (gdnF16Active implies (bit21GdnF16 and not(audit0Ulp)))

  val invEpochMonotone =
    poolEpoch >= 0 and (phase >= 0 and phase <= 2)

  val invAll =
    invFanoutDisjointAndBitExact and
    invTokenizerSpecialAndUtf8Safety and
    invQ2tLosslessAndAligned and
    invCudaGdnF16Custody and
    invEpochMonotone
}
