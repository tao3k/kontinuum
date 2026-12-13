// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue & Single-Fault Negative-Mutant Specification for P1/P2 Closures
// (A7 `2*H` Chunked CPS SRAM + `H <= h_cap` Guard, A6 Dynamic Persistent
// Work-Stealing + Last-WG Self-Reset, A9 Post-EOS Active-Mask KV/GDN Freeze,
// A10 Bounded Candidates + Distinct-Session k-Anonymity + Local-Verified Shield).

module persistent_cps_mimo_trace_jit_p1_closure {
  // Fault injection switches (all false in positive model; 1 true per negative mutant)
  const FAULT_UNBOUNDED_H_CAP : bool
  const FAULT_PREMATURE_CTRL_RESET : bool
  const FAULT_POST_EOS_CLOBBER : bool
  const FAULT_SINGLE_TENANT_K_INFLATE : bool
  const FAULT_GOSSIP_CLOBBER_LOCAL : bool

  // A7: 2*H chunked SRAM + in-kernel H <= h_cap guard
  var sramOverflowCount : int
  // A6: Dynamic persistent work-stealing across activeTgs
  var batchSize : int
  var activeTgs : int
  var claimedNext : int
  var rowsDone : int
  var doneWgs : int
  var duplicateRowError : bool
  // A9: Post-EOS active-mask freeze
  var stream0Active : bool
  var stream1Active : bool
  var stream0FinalSlotClobbered : bool
  // A10: Trace-JIT bounded candidates + distinct-session k-anon + conflict shield
  var candCount : int
  var candCap : int
  var sameSessionKAnon : int
  var localVerifiedCorrupted : bool

  action init = all {
    sramOverflowCount' = 0,
    batchSize' = 4,
    activeTgs' = 2,
    claimedNext' = 0,
    rowsDone' = 0,
    doneWgs' = 0,
    duplicateRowError' = false,
    stream0Active' = true,
    stream1Active' = true,
    stream0FinalSlotClobbered' = false,
    candCount' = 0,
    candCap' = 8,
    sameSessionKAnon' = 1,
    localVerifiedCorrupted' = false,
  }

  // A7: Kernel invocation with H > h_cap must fail-closed without writing SRAM
  action stepOversizedH = {
    val hReq = 3072
    val hCap = 2560
    val overflow = FAULT_UNBOUNDED_H_CAP and (hReq > hCap)
    all {
      sramOverflowCount' = if (overflow) sramOverflowCount + 1 else sramOverflowCount,
      batchSize' = batchSize,
      activeTgs' = activeTgs,
      claimedNext' = claimedNext,
      rowsDone' = rowsDone,
      doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError,
      stream0Active' = stream0Active,
      stream1Active' = stream1Active,
      stream0FinalSlotClobbered' = stream0FinalSlotClobbered,
      candCount' = candCount,
      candCap' = candCap,
      sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  // A6: Persistent WG atomic claim + last-WG reset
  action stepWorkSteal = {
    val canClaim = claimedNext < batchSize
    val nextClaim = claimedNext + 1
    val nextRows = if (canClaim) rowsDone + 1 else rowsDone
    val nextDone = if (canClaim) doneWgs else (if (doneWgs < activeTgs) doneWgs + 1 else doneWgs)
    val prematureReset = FAULT_PREMATURE_CTRL_RESET and (not(canClaim)) and (nextDone < activeTgs)
    val validReset = (not(canClaim)) and (nextDone == activeTgs)
    all {
      sramOverflowCount' = sramOverflowCount,
      batchSize' = batchSize,
      activeTgs' = activeTgs,
      claimedNext' = if (validReset or prematureReset) 0 else nextClaim,
      rowsDone' = if (validReset) 0 else nextRows,
      doneWgs' = if (validReset) 0 else nextDone,
      duplicateRowError' = (duplicateRowError or prematureReset),
      stream0Active' = stream0Active,
      stream1Active' = stream1Active,
      stream0FinalSlotClobbered' = stream0FinalSlotClobbered,
      candCount' = candCount,
      candCap' = candCap,
      sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  // A9: Stream 0 reaches EOS, then subsequent wave runs for stream 1
  action stepStream0Eos = all {
    sramOverflowCount' = sramOverflowCount,
    batchSize' = batchSize,
    activeTgs' = activeTgs,
    claimedNext' = claimedNext,
    rowsDone' = rowsDone,
    doneWgs' = doneWgs,
    duplicateRowError' = duplicateRowError,
    stream0Active' = false,
    stream1Active' = stream1Active,
    stream0FinalSlotClobbered' = stream0FinalSlotClobbered,
    candCount' = candCount,
    candCap' = candCap,
    sameSessionKAnon' = sameSessionKAnon,
    localVerifiedCorrupted' = localVerifiedCorrupted,
  }

  action stepPostEosWave = {
    val clobber = (not(stream0Active)) and FAULT_POST_EOS_CLOBBER
    all {
      sramOverflowCount' = sramOverflowCount,
      batchSize' = batchSize,
      activeTgs' = activeTgs,
      claimedNext' = claimedNext,
      rowsDone' = rowsDone,
      doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError,
      stream0Active' = stream0Active,
      stream1Active' = stream1Active,
      stream0FinalSlotClobbered' = (stream0FinalSlotClobbered or clobber),
      candCount' = candCount,
      candCap' = candCap,
      sameSessionKAnon' = sameSessionKAnon,
      localVerifiedCorrupted' = localVerifiedCorrupted,
    }
  }

  // A10: Candidate churn + same-session repeat + conflicting remote gossip
  action stepTraceJitAdversarial = {
    val nextCand = if (candCount < candCap) candCount + 1 else candCap
    val nextK = if (FAULT_SINGLE_TENANT_K_INFLATE) sameSessionKAnon + 1 else sameSessionKAnon
    val clobLocal = FAULT_GOSSIP_CLOBBER_LOCAL
    all {
      sramOverflowCount' = sramOverflowCount,
      batchSize' = batchSize,
      activeTgs' = activeTgs,
      claimedNext' = claimedNext,
      rowsDone' = rowsDone,
      doneWgs' = doneWgs,
      duplicateRowError' = duplicateRowError,
      stream0Active' = stream0Active,
      stream1Active' = stream1Active,
      stream0FinalSlotClobbered' = stream0FinalSlotClobbered,
      candCount' = nextCand,
      candCap' = candCap,
      sameSessionKAnon' = nextK,
      localVerifiedCorrupted' = (localVerifiedCorrupted or clobLocal),
    }
  }

  action step = any {
    stepOversizedH,
    stepWorkSteal,
    stepStream0Eos,
    stepPostEosWave,
    stepTraceJitAdversarial,
  }

  val invAll = all {
    sramOverflowCount == 0,
    not(duplicateRowError),
    rowsDone <= batchSize,
    not(stream0FinalSlotClobbered),
    candCount <= candCap,
    sameSessionKAnon == 1,
    not(localVerifiedCorrupted),
  }
}

module p1_closure_positive {
  import persistent_cps_mimo_trace_jit_p1_closure(
    FAULT_UNBOUNDED_H_CAP = false,
    FAULT_PREMATURE_CTRL_RESET = false,
    FAULT_POST_EOS_CLOBBER = false,
    FAULT_SINGLE_TENANT_K_INFLATE = false,
    FAULT_GOSSIP_CLOBBER_LOCAL = false,
  ).*

  run positiveTraceTest = init
    .then(stepOversizedH)
    .then(stepWorkSteal)
    .then(stepWorkSteal)
    .then(stepWorkSteal)
    .then(stepWorkSteal)
    .then(stepWorkSteal)
    .then(stepWorkSteal)
    .then(stepStream0Eos)
    .then(stepPostEosWave)
    .then(stepTraceJitAdversarial)
    .then(stepTraceJitAdversarial)
    .expect(invAll)
}

module neg_cps_unbounded_h_cap_overflows_sram {
  import persistent_cps_mimo_trace_jit_p1_closure(
    FAULT_UNBOUNDED_H_CAP = true,
    FAULT_PREMATURE_CTRL_RESET = false,
    FAULT_POST_EOS_CLOBBER = false,
    FAULT_SINGLE_TENANT_K_INFLATE = false,
    FAULT_GOSSIP_CLOBBER_LOCAL = false,
  ).*
}

module neg_work_steal_premature_ctrl_reset_duplicates_rows {
  import persistent_cps_mimo_trace_jit_p1_closure(
    FAULT_UNBOUNDED_H_CAP = false,
    FAULT_PREMATURE_CTRL_RESET = true,
    FAULT_POST_EOS_CLOBBER = false,
    FAULT_SINGLE_TENANT_K_INFLATE = false,
    FAULT_GOSSIP_CLOBBER_LOCAL = false,
  ).*
}

module neg_mimo_post_eos_clobbers_final_kv_gdn_slot {
  import persistent_cps_mimo_trace_jit_p1_closure(
    FAULT_UNBOUNDED_H_CAP = false,
    FAULT_PREMATURE_CTRL_RESET = false,
    FAULT_POST_EOS_CLOBBER = true,
    FAULT_SINGLE_TENANT_K_INFLATE = false,
    FAULT_GOSSIP_CLOBBER_LOCAL = false,
  ).*
}

module neg_trace_jit_single_tenant_inflates_k_anonymity {
  import persistent_cps_mimo_trace_jit_p1_closure(
    FAULT_UNBOUNDED_H_CAP = false,
    FAULT_PREMATURE_CTRL_RESET = false,
    FAULT_POST_EOS_CLOBBER = false,
    FAULT_SINGLE_TENANT_K_INFLATE = true,
    FAULT_GOSSIP_CLOBBER_LOCAL = false,
  ).*
}

module neg_trace_jit_gossip_clobbers_local_verified_entry {
  import persistent_cps_mimo_trace_jit_p1_closure(
    FAULT_UNBOUNDED_H_CAP = false,
    FAULT_PREMATURE_CTRL_RESET = false,
    FAULT_POST_EOS_CLOBBER = false,
    FAULT_SINGLE_TENANT_K_INFLATE = false,
    FAULT_GOSSIP_CLOBBER_LOCAL = true,
  ).*
}
